package com.nfcwallet.sync;

import com.nfcwallet.device.DeviceService;
import com.nfcwallet.device.PosDevice;
import com.nfcwallet.keys.KeyVault;
import com.nfcwallet.ledger.Journal;
import com.nfcwallet.ledger.JournalRepository;
import com.nfcwallet.ledger.LedgerService;
import com.nfcwallet.ledger.SyncBatch;
import com.nfcwallet.ledger.SyncBatchRepository;
import com.nfcwallet.wallet.Wallet;
import com.nfcwallet.wallet.WalletCounter;
import com.nfcwallet.wallet.WalletCounterRepository;
import com.nfcwallet.wallet.WalletRepository;
import com.nfcwallet.wallet.WalletService;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.LocalDateTime;
import java.util.ArrayList;
import java.util.Base64;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.Set;

/**
 * Offline queue reconciliation.
 *
 * Every offline transaction is signed by the POS device key. The server verifies the
 * signature, enforces idempotency, enforces the offline limits and applies the debits
 * to the ledger. The server ledger is the single source of truth.
 *
 * MULTI-POS ORDERING: the offline window (counter, txn count, spend) lives on the
 * CARD, which is shared by every terminal, so the same wallet can be charged from
 * POS A and POS B while both are offline. The two terminals sync independently and
 * therefore arrive in ANY order. This service therefore:
 *   - accepts an item whose counter is ahead of the server (early item from another
 *     terminal) instead of parking it in a retry loop that only closes if that other
 *     terminal ever comes back;
 *   - accepts an item whose counter is behind the server mirror but was never spent
 *     (late item from a terminal that was offline longer);
 *   - records every spent counter in wallet_counters, which is the actual replay /
 *     rollback detector: a restored or cloned card re-presents an already spent
 *     counter and is rejected (and freezes the wallet).
 *
 * Rejection classification: items are only kept by the device when "retryable".
 * Permanently rejected items are shown in the device's rejected list, not dropped
 * silently, and never block the wallet's offline exposure on that device.
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class SyncService {

    public record Item(String idempotencyKey, String walletCode, long amountPaise, int counter,
                       long timestampMs, String narration, String signatureBase64) {}

    public record ItemResult(String idempotencyKey, String status, String message, Long balancePaise,
                             boolean retryable) {}

    public record SyncRequest(long deviceId, List<Item> items) {}

    public record SyncResponse(long batchId, int applied, int rejected, int duplicates,
                               List<ItemResult> results, Map<String, WalletService.SnapshotDto> snapshots) {}

    private final DeviceService deviceService;
    private final KeyVault keyVault;
    private final JournalRepository journals;
    private final WalletRepository wallets;
    private final WalletCounterRepository usedCounters;
    private final LedgerService ledger;
    private final SyncBatchRepository batches;
    private final WalletService walletService;

    /**
     * Statuses the device should keep in its queue and retry on the next sync.
     * Nothing is retryable any more on purpose: an out-of-order item is APPLIED
     * now, and every other rejection is a real business decision. Keeping a
     * rejected item queued used to block that wallet's offline exposure on the
     * device forever.
     */
    private static final Set<String> RETRYABLE_STATUSES = Set.of();

    /** Canonical string that the device signs and the server verifies. Must match the app exactly. */
    public static String canonical(Item i) {
        String narration = i.narration() == null ? "" : i.narration();
        return "v1|" + i.idempotencyKey() + "|" + i.walletCode() + "|" + i.amountPaise()
                + "|" + i.counter() + "|" + i.timestampMs() + "|" + narration;
    }

    @Transactional
    public SyncResponse sync(SyncRequest req) {
        PosDevice device = deviceService.requireActive(req.deviceId());

        SyncBatch batch = batches.save(SyncBatch.builder()
                .deviceId(device.getId())
                .receivedAt(LocalDateTime.now())
                .appliedCount(0).rejectedCount(0)
                .build());

        int applied = 0, rejected = 0, duplicates = 0;
        List<ItemResult> results = new ArrayList<>();
        Set<String> walletsRejects = new HashSet<>();
        Map<String, WalletService.SnapshotDto> snapshots = new HashMap<>();
        Set<String> touched = new HashSet<>();

        // Apply in counter order when the client sends a mixed batch: the limits
        // (count / cumulative amount) are order-sensitive, the counter is not.
        List<Item> items = new ArrayList<>();
        if (req.items() != null) {
            items.addAll(req.items());
        }
        items.sort((a, b) -> Integer.compare(a.counter(), b.counter()));

        for (Item item : items) {
            touched.add(item.walletCode());
            String status;
            String message;
            Long balance = null;

            try {
                status = applyItem(device, item, snapshots, walletsRejects);
                message = null;
                if ("APPLIED".equals(status)) { applied++; balance = currentBalance(item.walletCode()); }
                else if ("DUPLICATE".equals(status)) { duplicates++; balance = currentBalance(item.walletCode()); }
                else { rejected++; message = status; }
            } catch (Exception e) {
                status = "REJECTED_ERROR";
                message = e.getMessage();
                rejected++;
                log.warn("Sync item rejected: {} -> {}", item.idempotencyKey(), e.getMessage());
            }
            boolean retryable = RETRYABLE_STATUSES.contains(status);
            results.add(new ItemResult(item.idempotencyKey(), status, message, balance, retryable));
        }

        // Wallets with zero rejections are fully caught up: their offline exposure is consumed.
        for (String code : touched) {
            if (!walletsRejects.contains(code)) {
                wallets.lockByCode(code).ifPresent(w -> {
                    w.setOfflineSpentPaise(0L);
                    w.setOfflineTxnCount(0);
                    wallets.save(w);
                });
            }
            WalletService.SnapshotDto snap = buildSnapshotFor(device.getId(), code);
            if (snap != null) snapshots.put(code, snap);
        }

        batch.setAppliedCount(applied);
        batch.setRejectedCount(rejected);
        batches.save(batch);

        return new SyncResponse(batch.getId(), applied, rejected, duplicates, results, snapshots);
    }

    private String applyItem(PosDevice device, Item item, Map<String, WalletService.SnapshotDto> snapshots,
                             Set<String> walletsRejects) {
        if (item.amountPaise() <= 0 || item.counter() <= 0) {
            walletsRejects.add(item.walletCode());
            return "REJECTED_INVALID_ITEM";
        }

        byte[] sig;
        try {
            sig = Base64.getDecoder().decode(item.signatureBase64());
        } catch (IllegalArgumentException e) {
            walletsRejects.add(item.walletCode());
            return "REJECTED_BAD_SIGNATURE";
        }
        if (!keyVault.verifyDeviceSignature(device.getPublicKey(), canonical(item), sig)) {
            walletsRejects.add(item.walletCode());
            ledger.audit("DEVICE", String.valueOf(device.getId()), "SYNC_BAD_SIGNATURE",
                    "wallet=" + item.walletCode() + " idem=" + item.idempotencyKey());
            return "REJECTED_BAD_SIGNATURE";
        }

        // Idempotency check FIRST: an honest re-send of an item this server already
        // applied is a DUPLICATE, never a rollback. This ordering is what makes
        // partial-sync recovery safe (network died after the server applied the
        // batch but before the device received the ack - the retry re-sends the
        // same items and must not be punished).
        if (journals.findByIdempotencyKey(item.idempotencyKey()).isPresent()) {
            return "DUPLICATE";
        }

        Optional<Wallet> wOpt = wallets.lockByCode(item.walletCode());
        if (wOpt.isEmpty()) {
            return "REJECTED_UNKNOWN_WALLET";
        }
        Wallet w = wOpt.get();

        if (w.getStatus() == Wallet.Status.FROZEN) {
            walletsRejects.add(item.walletCode());
            return "REJECTED_WALLET_FROZEN";
        }

        // Replay / rollback detection that does NOT depend on arrival order:
        // the card spends a counter exactly once, so seeing a counter that an
        // earlier offline transaction already consumed means this item comes
        // from a restored or cloned card image. (A genuine second POS always
        // presents the NEXT counter, and its items may arrive at any time.)
        if (usedCounters.existsByWalletIdAndCounter(w.getId(), item.counter())) {
            w.setStatus(Wallet.Status.FROZEN);
            wallets.save(w);
            walletsRejects.add(item.walletCode());
            ledger.audit("DEVICE", String.valueOf(device.getId()), "WALLET_FREEZE_COUNTER_REUSE",
                    "wallet=" + item.walletCode() + " serverCounter=" + w.getCounter()
                            + " itemCounter=" + item.counter() + " idem=" + item.idempotencyKey());
            return "REJECTED_ROLLBACK";
        }

        // Offline limits: per-transaction offline cap (stricter, separate from the
        // online cap), cumulative offline amount, and the offline transaction COUNT
        // since the last sync.
        if (item.amountPaise() > w.getMaxTxnOfflinePaise()) {
            walletsRejects.add(item.walletCode());
            return "REJECTED_OVER_TXN_LIMIT";
        }
        if (w.getOfflineSpentPaise() + item.amountPaise() > w.getOfflineCapPaise()) {
            walletsRejects.add(item.walletCode());
            return "REJECTED_OFFLINE_CAP";
        }
        if (w.getOfflineTxnLimit() > 0 && w.getOfflineTxnCount() + 1 > w.getOfflineTxnLimit()) {
            walletsRejects.add(item.walletCode());
            return "REJECTED_OFFLINE_TXN_COUNT";
        }
        if (w.getBalancePaise() - item.amountPaise() < 0) {
            walletsRejects.add(item.walletCode());
            ledger.audit("DEVICE", String.valueOf(device.getId()), "SYNC_INSUFFICIENT_FUNDS",
                    "wallet=" + item.walletCode() + " amount=" + item.amountPaise());
            return "REJECTED_INSUFFICIENT_FUNDS";
        }

        // Apply the offline debit. The counter mirror only ever moves FORWARD:
        // a late item from another terminal must not lower it below a state the
        // card has already moved past.
        w.setBalancePaise(w.getBalancePaise() - item.amountPaise());
        if (item.counter() > w.getCounter()) {
            w.setCounter(item.counter());
        }
        w.setOfflineSpentPaise(w.getOfflineSpentPaise() + item.amountPaise());
        w.setOfflineTxnCount(w.getOfflineTxnCount() + 1);
        wallets.save(w);

        usedCounters.save(WalletCounter.builder()
                .walletId(w.getId())
                .counter(item.counter())
                .usedAt(LocalDateTime.now())
                .build());

        Long merchantId = device.getMerchantId();
        Journal j = ledger.post(item.idempotencyKey(), Journal.Type.OFFLINE_PAYMENT, Journal.Channel.OFFLINE,
                merchantId, device.getId(), null,
                new LedgerService.Leg(com.nfcwallet.ledger.LedgerEntry.AccountType.CUSTOMER, item.walletCode()),
                new LedgerService.Leg(com.nfcwallet.ledger.LedgerEntry.AccountType.MERCHANT, String.valueOf(merchantId)),
                item.amountPaise());

        ledger.recordTxn(j.getId(), w.getId(), w.getCustomerId(), merchantId, item.amountPaise(),
                item.narration(), com.nfcwallet.ledger.PaymentTxn.Channel.OFFLINE, item.counter(),
                device.getId(), true);

        return "APPLIED";
    }

    private Long currentBalance(String code) {
        return wallets.findByCode(code).map(Wallet::getBalancePaise).orElse(null);
    }

    private WalletService.SnapshotDto buildSnapshotFor(long deviceId, String code) {
        try {
            return walletService.snapshot(code, deviceId);
        } catch (Exception e) {
            return null;
        }
    }
}
