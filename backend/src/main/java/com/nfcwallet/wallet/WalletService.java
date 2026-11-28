package com.nfcwallet.wallet;

import com.nfcwallet.common.Errors;
import com.nfcwallet.customer.Customer;
import com.nfcwallet.customer.CustomerRepository;
import com.nfcwallet.device.DeviceService;
import com.nfcwallet.keys.KeyVault;
import com.nfcwallet.ledger.Journal;
import com.nfcwallet.ledger.JournalRepository;
import com.nfcwallet.ledger.LedgerService;
import com.nfcwallet.ledger.PaymentTxn;
import com.nfcwallet.ledger.PaymentTxnRepository;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.security.SecureRandom;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.util.List;
import java.util.Optional;

@Service
@RequiredArgsConstructor
public class WalletService {

    public record LastTxnDto(long merchantId, long amountPaise, long epochSec) {}
    public record WrappedKeyDto(String eph, String iv, String ct, int keyVersion) {}
    public record SnapshotDto(String walletCode, long balancePaise, long maxTxnPaise, long maxTxnOfflinePaise,
                              long offlineCapPaise, long offlineSpentPaise, int offlineTxnLimit, int offlineTxnCount,
                              Long validUntilEpochSec, int counter, List<LastTxnDto> lastTwo,
                              WrappedKeyDto wrappedKey, String tagUid, String walletStatus, String qrId) {}
    public record TxnResultDto(long txnId, String type, String channel) {}
    public record WalletOpResponse(boolean duplicate, TxnResultDto txn, SnapshotDto snapshot) {}

    private static final String CODE_ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";
    private static final SecureRandom RANDOM = new SecureRandom();

    private final WalletRepository wallets;
    private final CustomerRepository customers;
    private final PaymentTxnRepository txns;
    private final JournalRepository journals;
    private final LedgerService ledger;
    private final KeyVault keyVault;
    private final DeviceService deviceService;
    private final com.nfcwallet.tag.NfcTagRepository tags;
    private final com.nfcwallet.qr.QrCredentialRepository qrCredentials;

    /** Fresh wallet snapshot + the wallet key wrapped to the requesting POS device. */
    @Transactional
    public SnapshotDto snapshot(String code, long deviceId) {
        Wallet w = lockByCode(code);
        deviceService.requireActive(deviceId);
        return buildSnapshot(w, deviceId);
    }

    /**
     * The customer's wallet, created on first credential issue (tag OR QR).
     *
     * Shared by TagService and QrCredentialService so a wallet created by QR
     * assignment carries exactly the same default limits as one created by
     * linking a tag - otherwise the two onboarding paths would enforce
     * different offline policies for the same product.
     */
    @Transactional
    public Wallet ensureWallet(Long customerId) {
        return wallets.findByCustomerId(customerId).orElseGet(() -> wallets.save(Wallet.builder()
                .customerId(customerId)
                .code(generateWalletCode())
                .balancePaise(0L)
                .maxTxnPaise(50000L)
                .maxTxnOfflinePaise(50000L)
                .offlineCapPaise(50000L)
                .offlineSpentPaise(0L)
                .offlineTxnLimit(5)
                .offlineTxnCount(0)
                .status(Wallet.Status.ACTIVE)
                .counter(0)
                .createdAt(LocalDateTime.now())
                .build()));
    }

    @Transactional
    public WalletOpResponse recharge(String code, RechargeCommand cmd) {
        Optional<Journal> existing = journals.findByIdempotencyKey(cmd.idempotencyKey());
        if (existing.isPresent()) {
            return duplicate(code, cmd.deviceId());
        }
        deviceService.requireActive(cmd.deviceId());

        Wallet w = lockByCode(code);
        requireUsable(w, null);

        // A QR recharge has no card to read: the printed paper carries no state,
        // so the customer PIN is the authorization and there is no counter to
        // check. (A QR customer never owns an NFC tag - one credential each.)
        if (cmd.pin() != null) {
            Customer customer = customers.findById(w.getCustomerId())
                    .orElseThrow(() -> Errors.notFound("Customer for wallet not found"));
            verifyPin(customer, cmd.pin());
        }

        // Tag-counter parity: the retailer must read the card before recharging.
        // Without this, a recharge on a tag carrying unsynced offline spends
        // overwrites the card with a server state that "un-spends" the offline
        // money, and the later sync of those offline items then looks like a
        // rollback attack (false freeze). Same rule NFC deduct already enforces.
        if (cmd.tagCounter() != null) {
            if (cmd.tagCounter() > w.getCounter()) {
                throw Errors.conflict("SYNC_REQUIRED",
                        "Card has unsynced offline transactions. Sync the offline queue first, then recharge.");
            }
            if (cmd.tagCounter() < w.getCounter()) {
                throw Errors.conflict("TAG_STALE",
                        "Card state is older than the server. Refresh the card from the customer profile and retry.");
            }
        }
        if (cmd.amountPaise() <= 0) {
            throw Errors.badRequest("INVALID_AMOUNT", "Amount must be positive");
        }

        long newBalance = w.getBalancePaise() + cmd.amountPaise();
        w.setBalancePaise(newBalance);
        w.setCounter(w.getCounter() + 1);
        wallets.save(w);

        Journal j = ledger.post(cmd.idempotencyKey(), Journal.Type.RECHARGE, cmd.method(),
                merchantOfDevice(cmd.deviceId()), cmd.deviceId(), cmd.userId(),
                new LedgerService.Leg(floatAccountFor(cmd.method()), cmd.method().name()),
                new LedgerService.Leg(com.nfcwallet.ledger.LedgerEntry.AccountType.CUSTOMER, code),
                cmd.amountPaise());

        SnapshotDto snapshot = buildSnapshot(w, cmd.deviceId());
        return new WalletOpResponse(false, new TxnResultDto(0, j.getType().name(), j.getChannel().name()), snapshot);
    }

    @Transactional
    public WalletOpResponse deduct(String code, DeductCommand cmd) {
        Optional<Journal> existing = journals.findByIdempotencyKey(cmd.idempotencyKey());
        if (existing.isPresent()) {
            return duplicate(code, cmd.deviceId());
        }
        deviceService.requireActive(cmd.deviceId());

        Wallet w = lockByCode(code);
        requireUsable(w, cmd.amountPaise());

        Customer customer = customers.findById(w.getCustomerId())
                .orElseThrow(() -> Errors.notFound("Customer for wallet not found"));

        if (cmd.channel() == PaymentTxn.Channel.QR) {
            verifyPin(customer, cmd.pin());
        } else {
            // NFC channel: the tag must be exactly in sync with the server.
            Integer tagCounter = cmd.tagCounter();
            if (tagCounter == null) {
                throw Errors.badRequest("TAG_COUNTER_REQUIRED", "NFC deducts must carry the tag counter");
            }
            if (tagCounter > w.getCounter()) {
                // Unsynchronized offline spends exist on the tag. Sync first, then retry.
                throw Errors.conflict("SYNC_REQUIRED", "Tag has unsynced offline transactions. Sync the offline queue and retry.");
            }
            if (tagCounter < w.getCounter()) {
                throw Errors.conflict("TAG_STALE", "Tag state is older than the server. Refresh the tag from the customer profile and retry.");
            }
        }

        long newBalance = w.getBalancePaise() - cmd.amountPaise();
        w.setBalancePaise(newBalance);
        // The wallet counter mirrors the TAG state: only NFC-channel operations
        // advance it (the card record carries it). A QR payment never touches
        // the physical card, so advancing the mirror here desynchronizes it from
        // every card in circulation - the queued offline items of that wallet
        // then arrive with counters "behind" the server and are falsely rejected
        // as rollback (the false-freeze bug). QR pays from the balance only.
        if (cmd.channel() == PaymentTxn.Channel.NFC) {
            w.setCounter(w.getCounter() + 1);
            // Online NFC write: the card is proven in sync with the server, so its
            // offline spend counters are reset to the original limits. The server
            // mirrors the reset so the next snapshot written to the card carries
            // zeroed offline counters (design: "offline details are reset back to
            // original limits" after a successful online authorization).
            w.setOfflineSpentPaise(0L);
            w.setOfflineTxnCount(0);
        }
        wallets.save(w);

        Long merchantId = merchantOfDevice(cmd.deviceId());
        Journal j = ledger.post(cmd.idempotencyKey(), Journal.Type.PAYMENT, Journal.Channel.valueOf(cmd.channel().name()),
                merchantId, cmd.deviceId(), cmd.userId(),
                new LedgerService.Leg(com.nfcwallet.ledger.LedgerEntry.AccountType.CUSTOMER, code),
                new LedgerService.Leg(com.nfcwallet.ledger.LedgerEntry.AccountType.MERCHANT, String.valueOf(merchantId)),
                cmd.amountPaise());

        PaymentTxn txn = ledger.recordTxn(j.getId(), w.getId(), w.getCustomerId(), merchantId,
                cmd.amountPaise(), cmd.narration(), cmd.channel(), cmd.tagCounter(), cmd.deviceId(), false);

        SnapshotDto snapshot = buildSnapshot(w, cmd.deviceId());
        return new WalletOpResponse(false,
                new TxnResultDto(txn.getId(), j.getType().name(), j.getChannel().name()), snapshot);
    }

    public String generateWalletCode() {
        StringBuilder sb = new StringBuilder("NW");
        for (int i = 0; i < 10; i++) {
            sb.append(CODE_ALPHABET.charAt(RANDOM.nextInt(CODE_ALPHABET.length())));
        }
        return sb.toString();
    }

    // ---------- internals ----------

    private Wallet lockByCode(String code) {
        return wallets.findByCode(code)
                .orElseThrow(() -> Errors.notFound("Wallet not found: " + code));
    }

    private void requireUsable(Wallet w, Long amount) {
        if (w.getStatus() != Wallet.Status.ACTIVE) {
            throw Errors.forbidden("WALLET_" + w.getStatus(), "Wallet is " + w.getStatus());
        }
        if (w.getValidUntil() != null && w.getValidUntil().isBefore(LocalDateTime.now())) {
            throw Errors.forbidden("WALLET_EXPIRED", "Wallet validity has expired");
        }
        if (amount != null) {
            if (amount <= 0) {
                throw Errors.badRequest("INVALID_AMOUNT", "Amount must be positive");
            }
            if (amount > w.getMaxTxnPaise()) {
                throw Errors.badRequest("OVER_TXN_LIMIT",
                        "Amount exceeds the per-transaction limit of " + w.getMaxTxnPaise() + " paise");
            }
            if (w.getBalancePaise() - amount < 0) {
                throw Errors.badRequest("INSUFFICIENT_FUNDS", "Insufficient balance");
            }
        }
    }

    private void verifyPin(Customer customer, String pin) {
        if (customer.getLockedUntil() != null && customer.getLockedUntil().isAfter(LocalDateTime.now())) {
            throw Errors.forbidden("PIN_LOCKED", "Too many wrong PIN attempts. Try again later.");
        }
        if (customer.getPinHash() == null) {
            throw Errors.badRequest("PIN_NOT_SET", "This customer has no PIN; QR payments are disabled until a PIN is set");
        }
        if (pin == null || !pin.matches("\\d{4,6}")) {
            throw Errors.badRequest("INVALID_PIN", "PIN must be 4-6 digits");
        }
        // bcrypt verification; 3 failures locks the wallet for 30 minutes
        if (!CustomerPinVerifier.matches(pin, customer.getPinHash())) {
            int failures = customer.getPinFailures() + 1;
            customer.setPinFailures(failures);
            if (failures >= 3) {
                customer.setLockedUntil(LocalDateTime.now().plusMinutes(30));
                ledger.audit("SYSTEM", "customer:" + customer.getId(), "PIN_LOCKED", "3 failed attempts");
            }
            customers.save(customer);
            throw Errors.forbidden("PIN_MISMATCH",
                    failures >= 3 ? "Too many wrong PIN attempts. Wallet locked for 30 minutes." : "Wrong PIN");
        }
        customer.setPinFailures(0);
        customer.setLockedUntil(null);
        customers.save(customer);
    }

    private Long merchantOfDevice(long deviceId) {
        return deviceService.requireActive(deviceId).getMerchantId();
    }

    private static com.nfcwallet.ledger.LedgerEntry.AccountType floatAccountFor(Journal.Channel method) {
        return com.nfcwallet.ledger.LedgerEntry.AccountType.FLOAT;
    }

    private WalletOpResponse duplicate(String code, long deviceId) {
        Wallet w = lockByCode(code);
        return new WalletOpResponse(true, null, buildSnapshot(w, deviceId));
    }

    private SnapshotDto buildSnapshot(Wallet w, long deviceId) {
        List<LastTxnDto> lastTwo = txns.findByWalletIdOrderByCreatedAtDescIdDesc(w.getId(),
                        org.springframework.data.domain.PageRequest.of(0, 2)).stream()
                .map(t -> new LastTxnDto(t.getMerchantId(), t.getAmountPaise(),
                        t.getCreatedAt().toInstant(ZoneOffset.UTC).getEpochSecond()))
                .toList();

        String tagUid = tags.findByWalletId(w.getId()).map(com.nfcwallet.tag.NfcTag::getUid).orElse(null);
        String qrId = qrCredentials.findByWalletId(w.getId())
                .filter(q -> q.getStatus() == com.nfcwallet.qr.QrCredential.Status.ACTIVE)
                .map(com.nfcwallet.qr.QrCredential::getQrId).orElse(null);

        KeyVault.WrappedKey wrapped = keyVault.wrapToDevice(keyVault.walletKey(w.getCode()),
                deviceService.requireActive(deviceId).getPublicKey());

        Long validUntil = w.getValidUntil() == null ? null
                : w.getValidUntil().toInstant(ZoneOffset.UTC).getEpochSecond();

        return new SnapshotDto(
                w.getCode(), w.getBalancePaise(), w.getMaxTxnPaise(), w.getMaxTxnOfflinePaise(),
                w.getOfflineCapPaise(), w.getOfflineSpentPaise(), w.getOfflineTxnLimit(), w.getOfflineTxnCount(),
                validUntil, w.getCounter(), lastTwo,
                new WrappedKeyDto(wrapped.ephPublicKeyBase64(), wrapped.ivBase64(), wrapped.cipherTextBase64(), 1),
                tagUid, w.getStatus().name(), qrId);
    }

    // ---------- commands ----------

    public record RechargeCommand(long amountPaise, Journal.Channel method, long deviceId, String idempotencyKey,
                                  Long userId, Integer tagCounter, String pin) {}
    public record DeductCommand(long amountPaise, String narration, PaymentTxn.Channel channel,
                                String pin, Integer tagCounter, long deviceId, String idempotencyKey, Long userId) {}
}
