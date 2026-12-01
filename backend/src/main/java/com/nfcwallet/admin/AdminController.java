package com.nfcwallet.admin;

import com.nfcwallet.common.Errors;
import com.nfcwallet.ledger.AuditLog;
import com.nfcwallet.ledger.AuditLogRepository;
import com.nfcwallet.ledger.LedgerEntry;
import com.nfcwallet.ledger.LedgerService;
import com.nfcwallet.wallet.Wallet;
import com.nfcwallet.wallet.WalletRepository;
import lombok.RequiredArgsConstructor;
import org.springframework.data.domain.PageRequest;
import org.springframework.web.bind.annotation.*;

import java.util.ArrayList;
import java.util.List;

@RestController
@RequestMapping("/api/admin")
@RequiredArgsConstructor
public class AdminController {

    private final WalletRepository wallets;
    private final LedgerService ledger;
    private final AuditLogRepository auditLog;

    public record StatusResponse(String walletCode, String status) {}

    @PostMapping("/wallets/{code}/freeze")
    public StatusResponse freeze(@PathVariable String code) {
        Wallet w = wallets.findByCode(code).orElseThrow(() -> Errors.notFound("Wallet not found"));
        w.setStatus(Wallet.Status.FROZEN);
        wallets.save(w);
        ledger.audit("USER", "admin", "WALLET_FREEZE_MANUAL", "wallet=" + code);
        return new StatusResponse(code, w.getStatus().name());
    }

    @PostMapping("/wallets/{code}/unfreeze")
    public StatusResponse unfreeze(@PathVariable String code) {
        Wallet w = wallets.findByCode(code).orElseThrow(() -> Errors.notFound("Wallet not found"));
        w.setStatus(Wallet.Status.ACTIVE);
        w.setOfflineSpentPaise(0L);
        w.setOfflineTxnCount(0);
        wallets.save(w);
        ledger.audit("USER", "admin", "WALLET_UNFREEZE", "wallet=" + code);
        return new StatusResponse(code, w.getStatus().name());
    }

    public record RebaseResponse(String walletCode, int fromCounter, int toCounter) {}

    /**
     * Forward-only counter rebase: declare the server counter at the value the
     * physical card already carries (e.g. after offline spends whose queue was
     * lost, or a re-seeded database). The wallet balance is NOT touched - the
     * admin must recompute it (see /reconcile) or accept the card's balance via
     * a re-issue. Refusing to go backwards keeps this a recovery tool, not a
     * rollback primitive: a lower targetCounter is rejected.
     */
    @PostMapping("/wallets/{code}/rebase")
    public RebaseResponse rebase(@PathVariable String code, @RequestParam int targetCounter) {
        Wallet w = wallets.findByCode(code).orElseThrow(() -> Errors.notFound("Wallet not found"));
        if (targetCounter < w.getCounter()) {
            throw Errors.badRequest("REBASE_BACKWARDS",
                    "Refusing to rebase backwards: server counter is already " + w.getCounter());
        }
        int from = w.getCounter();
        w.setCounter(targetCounter);
        // The card at targetCounter is treated as freshly synced: offline
        // exposure starts from zero again.
        w.setOfflineSpentPaise(0L);
        w.setOfflineTxnCount(0);
        if (w.getStatus() == Wallet.Status.FROZEN) {
            w.setStatus(Wallet.Status.ACTIVE);
        }
        wallets.save(w);
        ledger.audit("USER", "admin", "WALLET_REBASE",
                "wallet=" + code + " counter " + from + " -> " + targetCounter);
        return new RebaseResponse(code, from, targetCounter);
    }

    public record DriftRow(String walletCode, long cachedBalancePaise, Long ledgerBalancePaise, long driftPaise) {}
    public record ReconcileResponse(int walletsChecked, List<DriftRow> drift) {}

    /** Recompute every wallet balance from the double-entry ledger and report drift. */
    @GetMapping("/reconcile")
    public ReconcileResponse reconcile() {
        List<DriftRow> drift = new ArrayList<>();
        List<Wallet> all = wallets.findAll();
        for (Wallet w : all) {
            Long ledgerBalance = ledger.ledgerBalance(LedgerEntry.AccountType.CUSTOMER, w.getCode());
            long ledgerVal = ledgerBalance == null ? 0L : ledgerBalance;
            if (ledgerVal != w.getBalancePaise()) {
                drift.add(new DriftRow(w.getCode(), w.getBalancePaise(), ledgerVal,
                        w.getBalancePaise() - ledgerVal));
            }
        }
        return new ReconcileResponse(all.size(), drift);
    }

    public record AuditRow(long id, String actorType, String actorId, String action, String detail, String createdAt) {}

    @GetMapping("/audit")
    public List<AuditRow> audit(@RequestParam(defaultValue = "50") int limit) {
        int capped = Math.min(Math.max(limit, 1), 200);
        return auditLog.findAll(PageRequest.of(0, capped)).stream()
                .map(a -> new AuditRow(a.getId(), a.getActorType().name(), a.getActorId(),
                        a.getAction(), a.getDetail(), a.getCreatedAt().toString()))
                .toList();
    }
}
