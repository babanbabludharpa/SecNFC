package com.nfcwallet.qr;

import com.nfcwallet.common.Errors;
import com.nfcwallet.config.JwtAuthFilter;
import com.nfcwallet.customer.Customer;
import com.nfcwallet.customer.CustomerRepository;
import com.nfcwallet.ledger.LedgerService;
import com.nfcwallet.ledger.PaymentTxn;
import com.nfcwallet.tag.NfcTag;
import com.nfcwallet.tag.NfcTagRepository;
import com.nfcwallet.wallet.Wallet;
import com.nfcwallet.wallet.WalletRepository;
import com.nfcwallet.wallet.WalletService;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.LocalDateTime;
import java.util.Optional;

/**
 * Printed-QR credential lifecycle: assign, print/reprint, revoke, redeem.
 *
 * Rules mirrored from the tag side (a wallet carries exactly one credential):
 *  - a customer with a live NFC tag cannot get a QR (WALLET_HAS_TAG), and
 *    TagService refuses the reverse (WALLET_HAS_QR);
 *  - revoking/losing a QR freezes the wallet, exactly like retiring a tag;
 *  - assigning a replacement QR reactivates the wallet and rotates the qrId, so
 *    the previously printed paper stops resolving immediately;
 *  - a QR payment is ONLINE ONLY. It is a deferred-authorization flow: the
 *    server authorizes against the live balance and the customer PIN, so there
 *    is nothing to replay and no window to double spend. (Offline paper QR is
 *    impossible to secure the same way as the tag - paper cannot carry the
 *    counter/limits that make an offline tap safe - see the design notes.)
 */
@Service
@RequiredArgsConstructor
public class QrCredentialService {

    private final QrCredentialRepository qrs;
    private final NfcTagRepository tags;
    private final CustomerRepository customers;
    private final WalletRepository wallets;
    private final WalletService walletService;
    private final QrTokenService tokens;
    private final LedgerService ledger;

    public record QrCardDto(String qrId, String token, String walletCode, String status,
                            int printCount, boolean alreadyAssigned,
                            WalletService.SnapshotDto snapshot) {}

    public record StatusDto(String qrId, String status, String walletCode) {}

    public record RedeemDto(String qrId, String walletCode, boolean duplicate,
                            WalletService.SnapshotDto snapshot) {}

    /**
     * Assign (or hand back) the customer's printed QR.
     *
     * Idempotent on purpose: onboarding a customer twice must show the SAME
     * printed card instead of silently invalidating paper the customer already
     * has. A replacement QR (lost/damaged print) rotates the qrId.
     */
    @Transactional
    public QrCardDto assign(long customerId, long deviceId) {
        Customer customer = customers.findById(customerId)
                .orElseThrow(() -> Errors.notFound("Customer not found"));
        if (customer.getPinHash() == null) {
            throw Errors.conflict("QR_NEEDS_PIN",
                    "Set a PIN for this customer first. A printed QR is only safe because every "
                            + "payment needs that PIN; without one the card would be a bearer token.");
        }

        Wallet wallet = walletService.ensureWallet(customerId);

        // tag XOR qr
        tags.findByWalletId(wallet.getId())
                .filter(t -> t.getStatus() == NfcTag.Status.ACTIVE || t.getStatus() == NfcTag.Status.PENDING)
                .ifPresent(t -> {
                    throw Errors.conflict("WALLET_HAS_TAG",
                            "This customer already has an NFC tag (" + t.getUid() + "). A wallet carries "
                                    + "either a tag or a printed QR, not both. Retire the tag first if the "
                                    + "customer is switching to QR.");
                });

        Optional<QrCredential> existing = qrs.findByWalletId(wallet.getId());
        if (existing.isPresent() && existing.get().getStatus() == QrCredential.Status.ACTIVE) {
            return dto(existing.get(), wallet, true, deviceId);
        }

        String previous = existing.map(q -> q.getStatus().name()).orElse(null);
        QrCredential qr = existing.orElseGet(QrCredential::new);
        qr.setQrId(tokens.newQrId());
        qr.setWalletId(wallet.getId());
        qr.setStatus(QrCredential.Status.ACTIVE);
        qr.setTokenVersion(1);
        qr.setIssuedAt(LocalDateTime.now());
        qr.setRevokedAt(null);
        qr.setPrintCount(1);
        qrs.save(qr);

        // Replacement paper for a lost/revoked QR: the old card is already dead
        // (its qrId no longer exists), so the wallet must not stay frozen.
        boolean replacement = previous != null
                && (previous.equals(QrCredential.Status.LOST.name())
                    || previous.equals(QrCredential.Status.REVOKED.name()));
        if (wallet.getStatus() == Wallet.Status.FROZEN && replacement) {
            wallet.setStatus(Wallet.Status.ACTIVE);
            wallet.setOfflineSpentPaise(0L);
            wallet.setOfflineTxnCount(0);
            wallets.save(wallet);
            ledger.audit("USER", actor(), "WALLET_REACTIVATED_ON_QR_REASSIGN",
                    "wallet=" + wallet.getCode() + " previousQrStatus=" + previous);
        }

        ledger.audit("USER", actor(), "QR_ASSIGN",
                "qrId=" + qr.getQrId() + " wallet=" + wallet.getCode()
                        + " customer=" + customerId
                        + (previous == null ? "" : " replacedStatus=" + previous));
        return dto(qr, wallet, false, deviceId);
    }

    /** Hand the token back for another print (same physical card). */
    @Transactional
    public QrCardDto reprint(String qrId, long deviceId) {
        QrCredential qr = require(qrId);
        if (qr.getStatus() != QrCredential.Status.ACTIVE) {
            throw Errors.conflict("QR_NOT_ACTIVE",
                    "This QR is " + qr.getStatus() + " and cannot be reprinted. Issue a new one.");
        }
        Wallet wallet = wallets.findById(qr.getWalletId())
                .orElseThrow(() -> Errors.notFound("Wallet for this QR not found"));
        qr.setPrintCount(qr.getPrintCount() + 1);
        qrs.save(qr);
        ledger.audit("USER", actor(), "QR_REPRINT", "qrId=" + qrId + " wallet=" + wallet.getCode()
                + " printCount=" + qr.getPrintCount());
        return dto(qr, wallet, true, deviceId);
    }

    /**
     * Revoke / report lost. Both freeze the wallet (same policy as retire/lost on
     * a tag) so a photographed QR stops being useful the moment the shop knows.
     */
    @Transactional
    public StatusDto revoke(String qrId, String reason) {
        QrCredential qr = require(qrId);
        QrCredential.Status target = "LOST".equalsIgnoreCase(reason)
                ? QrCredential.Status.LOST : QrCredential.Status.REVOKED;
        qr.setStatus(target);
        qr.setRevokedAt(LocalDateTime.now());
        qrs.save(qr);

        Wallet wallet = wallets.findById(qr.getWalletId()).orElse(null);
        if (wallet != null && wallet.getStatus() == Wallet.Status.ACTIVE) {
            wallet.setStatus(Wallet.Status.FROZEN);
            wallets.save(wallet);
        }
        ledger.audit("USER", actor(), target == QrCredential.Status.LOST ? "QR_LOST" : "QR_REVOKE",
                "qrId=" + qrId + " wallet=" + (wallet == null ? "?" : wallet.getCode()));
        return new StatusDto(qrId, target.name(), wallet == null ? null : wallet.getCode());
    }

    /** Current credential of a customer, if any (used by the customer screen). */
    @Transactional(readOnly = true)
    public Optional<QrCardDto> forCustomer(long customerId) {
        return wallets.findByCustomerId(customerId)
                .flatMap(w -> qrs.findByWalletId(w.getId())
                        .map(qr -> new QrCardDto(qr.getQrId(), tokens.tokenFor(qr.getQrId()),
                                w.getCode(), qr.getStatus().name(), qr.getPrintCount(), true, null)));
    }

    /**
     * Redeem a scanned token: resolve the credential, then run the normal QR
     * deduction (PIN + live balance + per-txn limits). Nothing about the payment
     * is trusted from the QR itself - it is only a pointer.
     */
    @Transactional
    public RedeemDto redeem(String token, long amountPaise, String narration, String pin,
                            long deviceId, String idempotencyKey, Long userId) {
        QrCredential qr = activeCredential(token);
        Wallet wallet = wallets.findById(qr.getWalletId())
                .orElseThrow(() -> Errors.notFound("Wallet for this QR not found"));

        WalletService.WalletOpResponse resp = walletService.deduct(wallet.getCode(),
                new WalletService.DeductCommand(amountPaise, narration, PaymentTxn.Channel.QR,
                        pin, null, deviceId, idempotencyKey, userId));

        return new RedeemDto(qr.getQrId(), wallet.getCode(), resp.duplicate(), resp.snapshot());
    }

    /**
     * Recharge the wallet behind a scanned printed QR.
     *
     * Counter top-up, not a payment: the shop takes the cash (or the mock UPI)
     * and credits the customer. The QR is the way to find the wallet when the
     * customer has no card to read, and the PIN proves the credit is going to
     * the owner of the card, so a picked-up piece of paper cannot be used to
     * probe balances.
     */
    @Transactional
    public WalletService.WalletOpResponse recharge(String token, long amountPaise, String method,
                                                   String pin, long deviceId, String idempotencyKey,
                                                   Long userId) {
        QrCredential qr = activeCredential(token);
        Wallet wallet = wallets.findById(qr.getWalletId())
                .orElseThrow(() -> Errors.notFound("Wallet for this QR not found"));

        com.nfcwallet.ledger.Journal.Channel channel = "MOCK_UPI".equalsIgnoreCase(method)
                ? com.nfcwallet.ledger.Journal.Channel.MOCK_UPI
                : com.nfcwallet.ledger.Journal.Channel.CASH;
        WalletService.WalletOpResponse resp = walletService.recharge(wallet.getCode(),
                new WalletService.RechargeCommand(amountPaise, channel, deviceId, idempotencyKey,
                        userId, null, pin));

        ledger.audit("USER", actor(), "QR_RECHARGE",
                "qrId=" + qr.getQrId() + " wallet=" + wallet.getCode() + " amountPaise=" + amountPaise);
        return resp;
    }

    // ---------- internals ----------

    /**
     * Resolve a scanned token to a live credential. The MAC is checked first
     * (tokens.requireQrId), so an edited/forged paper never reaches the lookup.
     */
    private QrCredential activeCredential(String token) {
        String qrId = tokens.requireQrId(token);
        QrCredential qr = qrs.findByQrId(qrId).orElseThrow(() -> Errors.badRequest("QR_UNKNOWN",
                "This QR is not registered for any wallet. It may be an old card - get a new QR printed."));
        if (qr.getStatus() != QrCredential.Status.ACTIVE) {
            throw Errors.conflict("QR_" + qr.getStatus(),
                    "This QR is " + qr.getStatus() + " and cannot be used. Ask for a replacement card.");
        }
        return qr;
    }

    private QrCredential require(String qrId) {
        return qrs.findByQrId(qrId == null ? "" : qrId.trim().toUpperCase())
                .orElseThrow(() -> Errors.notFound("QR not found: " + qrId));
    }

    private QrCardDto dto(QrCredential qr, Wallet wallet, boolean alreadyAssigned, long deviceId) {
        return new QrCardDto(qr.getQrId(), tokens.tokenFor(qr.getQrId()), wallet.getCode(),
                qr.getStatus().name(), qr.getPrintCount(), alreadyAssigned,
                walletService.snapshot(wallet.getCode(), deviceId));
    }

    private static String actor() {
        JwtAuthFilter.Principal principal = JwtAuthFilter.current();
        return principal == null ? "SYSTEM" : String.valueOf(principal.userId());
    }
}
