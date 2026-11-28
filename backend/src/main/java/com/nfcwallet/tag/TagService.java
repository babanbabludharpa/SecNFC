package com.nfcwallet.tag;

import com.nfcwallet.common.Errors;
import com.nfcwallet.config.JwtAuthFilter;
import com.nfcwallet.customer.Customer;
import com.nfcwallet.customer.CustomerRepository;
import com.nfcwallet.ledger.LedgerService;
import com.nfcwallet.wallet.Wallet;
import com.nfcwallet.wallet.WalletRepository;
import com.nfcwallet.wallet.WalletService;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.LocalDateTime;
import java.util.Optional;

/**
 * Tag lifecycle: issue, reissue (replace plastic), retire, report lost.
 *
 * A wallet owns exactly one tag row (tags.wallet_id is UNIQUE). Replacing a
 * card therefore MOVES that row to the new physical UID instead of inserting a
 * second one - which is what used to fail with a constraint violation, making
 * "reissue" appear broken. Retiring/ losing a card freezes its wallet so the
 * old plastic stops working; issuing the replacement reactivates the wallet, so
 * the customer is not left with a dead card.
 */
@Service
@RequiredArgsConstructor
public class TagService {

    private final NfcTagRepository tags;
    private final CustomerRepository customers;
    private final WalletRepository wallets;
    private final WalletService walletService;
    private final com.nfcwallet.qr.QrCredentialRepository qrCredentials;
    private final LedgerService ledger;

    /**
     * Link a physical tag (by UID read over NFC) to a customer.
     * Creates the wallet if the customer does not have one yet.
     */
    @Transactional
    public IssueResult issue(String uid, long customerId, long deviceId) {
        String normalizedUid = normalizeUid(uid);
        Customer customer = customers.findById(customerId)
                .orElseThrow(() -> Errors.notFound("Customer not found"));
        Wallet wallet = walletService.ensureWallet(customer.getId());
        return link(wallet, normalizedUid, deviceId);
    }

    /**
     * Replace a customer's card (lost / stolen / damaged / retired plastic).
     *
     * Retires the old tag, links the new physical UID to the SAME wallet and
     * reactivates the wallet if it was frozen by the lost/retire, so the
     * replacement card is usable immediately. The caller then writes the
     * returned snapshot onto the new card.
     */
    @Transactional
    public IssueResult reissue(String previousUid, String newUid, long customerId, long deviceId) {
        String normalizedNew = normalizeUid(newUid);
        Customer customer = customers.findById(customerId)
                .orElseThrow(() -> Errors.notFound("Customer not found"));
        Wallet wallet = wallets.findByCustomerId(customerId).orElseThrow(() ->
                Errors.conflict("NO_WALLET", "This customer has no wallet yet. Issue a tag first."));

        if (previousUid != null && !previousUid.isBlank()) {
            String normalizedOld = normalizeUid(previousUid);
            NfcTag old = tags.findByUid(normalizedOld).orElseThrow(() ->
                    Errors.notFound("Tag not found: " + normalizedOld));
            if (!old.getWalletId().equals(wallet.getId())) {
                throw Errors.conflict("TAG_NOT_OWNED",
                        "Tag " + normalizedOld + " does not belong to this customer's wallet.");
            }
            if (old.getStatus() != NfcTag.Status.RETIRED) {
                old.setStatus(NfcTag.Status.RETIRED);
                tags.save(old);
                ledger.audit("USER", String.valueOf(JwtAuthFilter.current().userId()), "TAG_RETIRE_FOR_REISSUE",
                        "uid=" + normalizedOld + " wallet=" + wallet.getCode());
            }
        }
        return link(wallet, normalizedNew, deviceId);
    }

    /**
     * Bind [uid] to [wallet] as its ACTIVE card.
     *
     * Guards:
     *  - a tag that is ACTIVE/PENDING anywhere cannot be handed out again
     *    (retire it first);
     *  - a wallet that already has an ACTIVE/PENDING tag cannot get a second one.
     *
     * A RETIRED/LOST tag row is REUSED (tags.wallet_id and tags.uid are both
     * UNIQUE): either the row of the UID being re-issued to a new customer, or
     * the row of this wallet when the customer gets new plastic.
     */
    private IssueResult link(Wallet wallet, String uid, long deviceId) {
        // A wallet carries exactly one credential: an NFC tag XOR a printed QR.
        // Without this guard a customer could hold both and the "offline tap"
        // and "online QR" paths would authorize against the same balance with
        // two different replay stories.
        qrCredentials.findByWalletId(wallet.getId())
                .filter(q -> q.getStatus() == com.nfcwallet.qr.QrCredential.Status.ACTIVE)
                .ifPresent(q -> {
                    throw Errors.conflict("WALLET_HAS_QR",
                            "This customer's wallet is on a printed QR card (" + q.getQrId() + "). "
                                    + "Revoke that QR first if the customer is switching to an NFC tag.");
                });

        Optional<NfcTag> sameUid = tags.findByUid(uid);
        if (sameUid.isPresent() && isLive(sameUid.get())) {
            throw Errors.conflict("TAG_ALREADY_ASSIGNED",
                    "This tag is already assigned to a wallet and cannot be assigned to anyone else. " +
                    "Retire it first (tag UID " + uid + "), then reissue.");
        }
        Optional<NfcTag> rowForWallet = tags.findByWalletId(wallet.getId());
        if (rowForWallet.isPresent() && isLive(rowForWallet.get())) {
            throw Errors.conflict("WALLET_HAS_TAG",
                    "This customer already has an active tag linked. Retire it or report it lost, then reissue.");
        }

        NfcTag tag;
        String previousStatus = null;
        if (sameUid.isPresent()) {
            tag = sameUid.get();
            previousStatus = tag.getStatus().name();
            // This wallet still owns an old (LOST/RETIRED) row: free it first,
            // otherwise moving this row onto the wallet violates the UNIQUE.
            if (rowForWallet.isPresent() && !rowForWallet.get().getId().equals(tag.getId())) {
                tags.delete(rowForWallet.get());
                tags.flush();
            }
            tag.setWalletId(wallet.getId());
        } else if (rowForWallet.isPresent()) {
            // New plastic for this wallet: MOVE its row to the new UID.
            tag = rowForWallet.get();
            previousStatus = tag.getStatus().name();
            tag.setUid(uid);
        } else {
            tag = new NfcTag();
            tag.setUid(uid);
            tag.setWalletId(wallet.getId());
        }

        tag.setStatus(NfcTag.Status.ACTIVE);
        tag.setKeyVersion(1);
        tag.setIssuedAt(LocalDateTime.now());
        tag = tags.save(tag);

        // Fresh plastic starts with a clean offline window. A wallet frozen by
        // the previous card being LOST/RETIRED comes back to life here - the
        // replacement card must be usable without an extra admin step.
        boolean replacedPlastic = previousStatus != null
                && (previousStatus.equals(NfcTag.Status.LOST.name())
                    || previousStatus.equals(NfcTag.Status.RETIRED.name()));
        if (wallet.getStatus() == Wallet.Status.FROZEN && replacedPlastic) {
            wallet.setStatus(Wallet.Status.ACTIVE);
            wallet.setOfflineSpentPaise(0L);
            wallet.setOfflineTxnCount(0);
            wallets.save(wallet);
            ledger.audit("USER", String.valueOf(JwtAuthFilter.current().userId()),
                    "WALLET_REACTIVATED_ON_REISSUE",
                    "wallet=" + wallet.getCode() + " previousTagStatus=" + previousStatus);
        }

        WalletService.SnapshotDto snapshot = walletService.snapshot(wallet.getCode(), deviceId);

        ledger.audit("USER", String.valueOf(JwtAuthFilter.current().userId()), "TAG_ISSUE",
                "uid=" + uid + " wallet=" + wallet.getCode() + " customer=" + wallet.getCustomerId()
                        + (previousStatus == null ? "" : " replacedStatus=" + previousStatus));

        return new IssueResult(tag.getUid(), tag.getStatus().name(), wallet.getCode(), snapshot);
    }

    private static boolean isLive(NfcTag tag) {
        return tag.getStatus() == NfcTag.Status.ACTIVE || tag.getStatus() == NfcTag.Status.PENDING;
    }

    public record IssueResult(String tagUid, String tagStatus, String walletCode,
                              WalletService.SnapshotDto snapshot) {}

    /**
     * Retire a tag: marks it RETIRED (freeing the UID for reissue to another
     * customer) and freezes its wallet, so the retired card itself stops
     * working even before any counter check. Used when a customer returns a
     * card or when the card data is being moved to new plastic.
     */
    @Transactional
    public StatusResult retire(String uid) {
        return closeTag(uid, NfcTag.Status.RETIRED, "TAG_RETIRE");
    }

    /**
     * Mark a tag LOST (reported by the customer): the wallet is frozen and the
     * card's data becomes useless the moment the server next sees it.
     */
    @Transactional
    public StatusResult markLost(String uid) {
        return closeTag(uid, NfcTag.Status.LOST, "TAG_LOST");
    }

    /** Shared retire/lost implementation - idempotent, so a double tap is safe. */
    private StatusResult closeTag(String uid, NfcTag.Status status, String auditAction) {
        String normalizedUid = normalizeUid(uid);
        NfcTag tag = tags.findByUid(normalizedUid)
                .orElseThrow(() -> Errors.notFound("Tag not found: " + normalizedUid));
        tag.setStatus(status);
        tags.save(tag);

        wallets.findById(tag.getWalletId()).ifPresent(w -> {
            if (w.getStatus() == Wallet.Status.ACTIVE) {
                w.setStatus(Wallet.Status.FROZEN);
                wallets.save(w);
            }
        });

        JwtAuthFilter.Principal principal = JwtAuthFilter.current();
        ledger.audit("USER", String.valueOf(principal.userId()), auditAction,
                "uid=" + normalizedUid + " walletId=" + tag.getWalletId());
        return new StatusResult(normalizedUid, tag.getStatus().name());
    }

    public record StatusResult(String uid, String status) {}

    private static String normalizeUid(String uid) {
        String cleaned = uid == null ? "" : uid.replaceAll("[^0-9a-fA-F]", "").toUpperCase();
        if (cleaned.length() != 16) { // ICODE SLIX UID = 8 bytes
            throw Errors.badRequest("INVALID_UID", "Tag UID must be 16 hex characters (8 bytes), got: " + cleaned);
        }
        return cleaned;
    }
}
