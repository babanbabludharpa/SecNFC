package com.nfcwallet.ledger;

import lombok.RequiredArgsConstructor;
import org.springframework.data.domain.PageRequest;
import org.springframework.stereotype.Service;

import java.time.LocalDateTime;
import java.util.List;
import java.util.Optional;

@Service
@RequiredArgsConstructor
public class LedgerService {

    private final JournalRepository journals;
    private final LedgerEntryRepository entries;
    private final PaymentTxnRepository txns;
    private final AuditLogRepository audit;

    /**
     * Post a double-entry journal: exactly two legs, debits must equal credits.
     * The caller is responsible for wallet balance mutation and locking.
     */
    public Journal post(String idempotencyKey, Journal.Type type, Journal.Channel channel,
                        Long merchantId, Long deviceId, Long createdBy,
                        Leg debitLeg, Leg creditLeg, long amountPaise) {
        if (amountPaise <= 0) {
            throw new IllegalArgumentException("amountPaise must be positive");
        }
        Journal j = journals.save(Journal.builder()
                .idempotencyKey(idempotencyKey)
                .type(type)
                .channel(channel)
                .merchantId(merchantId)
                .deviceId(deviceId)
                .createdBy(createdBy)
                .createdAt(LocalDateTime.now())
                .build());

        entries.save(buildEntry(j.getId(), debitLeg, amountPaise, true));
        entries.save(buildEntry(j.getId(), creditLeg, amountPaise, false));
        return j;
    }

    public PaymentTxn recordTxn(Long journalId, Long walletId, Long customerId, Long merchantId,
                                long amountPaise, String narration, PaymentTxn.Channel channel,
                                Integer tagCounter, Long deviceId, boolean offline) {
        return txns.save(PaymentTxn.builder()
                .journalId(journalId)
                .walletId(walletId)
                .customerId(customerId)
                .merchantId(merchantId)
                .amountPaise(amountPaise)
                .narration(narration)
                .channel(channel)
                .tagCounter(tagCounter)
                .deviceId(deviceId)
                .offline(offline)
                .createdAt(LocalDateTime.now())
                .build());
    }

    public List<PaymentTxn> recentTxns(Long walletId, int limit) {
        return txns.findByWalletIdOrderByCreatedAtDescIdDesc(walletId,
                org.springframework.data.domain.PageRequest.of(0, limit));
    }

    /**
     * Every movement on one wallet, newest first, in BOTH directions: a recharge
     * credits the customer account, a payment / offline spend debits it. Read
     * from the ledger rather than payment_txns, because recharges are only ever
     * posted as journals - payment_txns holds spends alone.
     */
    public List<HistoryRow> walletHistory(String walletCode, int limit) {
        return entries.findByAccountTypeAndAccountRefOrderByCreatedAtDescIdDesc(
                        LedgerEntry.AccountType.CUSTOMER, walletCode, PageRequest.of(0, limit))
                .stream()
                .map(this::toHistoryRow)
                .toList();
    }

    private HistoryRow toHistoryRow(LedgerEntry entry) {
        Journal journal = journals.findById(entry.getJournalId()).orElse(null);
        Optional<PaymentTxn> txn = txns.findByJournalId(entry.getJournalId());
        boolean credit = entry.getCreditPaise() != null && entry.getCreditPaise() > 0;
        long amountPaise = credit
                ? (entry.getCreditPaise() == null ? 0L : entry.getCreditPaise())
                : (entry.getDebitPaise() == null ? 0L : entry.getDebitPaise());
        return new HistoryRow(
                entry.getId(),
                amountPaise,
                credit,
                txn.map(PaymentTxn::getNarration).orElse(null),
                journal == null ? "SYSTEM" : journal.getChannel().name(),
                journal == null ? Journal.Type.ADJUSTMENT.name() : journal.getType().name(),
                txn.map(t -> Boolean.TRUE.equals(t.getOffline())).orElse(false),
                journal == null ? entry.getCreatedAt() : journal.getCreatedAt(),
                journal == null ? null : journal.getMerchantId());
    }

    /** One wallet movement: credit = money in (recharge), debit = money out. */
    public record HistoryRow(long id, long amountPaise, boolean credit, String narration,
                             String channel, String type, boolean offline,
                             LocalDateTime createdAt, Long merchantId) {}

    public Long ledgerBalance(LedgerEntry.AccountType type, String ref) {
        return entries.ledgerBalance(type, ref);
    }

    public void audit(String actorType, String actorId, String action, String detail) {
        audit.save(AuditLog.builder()
                .actorType(AuditLog.ActorType.valueOf(actorType))
                .actorId(actorId)
                .action(action)
                .detail(detail)
                .createdAt(LocalDateTime.now())
                .build());
    }

    private LedgerEntry buildEntry(Long journalId, Leg leg, long amountPaise, boolean debit) {
        return LedgerEntry.builder()
                .journalId(journalId)
                .accountType(leg.type())
                .accountRef(leg.ref())
                .debitPaise(debit ? amountPaise : 0L)
                .creditPaise(debit ? 0L : amountPaise)
                .createdAt(LocalDateTime.now())
                .build();
    }

    public record Leg(LedgerEntry.AccountType type, String ref) {}
}
