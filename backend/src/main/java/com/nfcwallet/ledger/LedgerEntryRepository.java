package com.nfcwallet.ledger;

import org.springframework.data.domain.Pageable;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Query;

import java.util.List;

public interface LedgerEntryRepository extends JpaRepository<LedgerEntry, Long> {

    /** Signed ledger balance for an account (credits - debits); null when the account has no entries. */
    @Query("SELECT SUM(e.creditPaise) - SUM(e.debitPaise) FROM LedgerEntry e " +
            "WHERE e.accountType = :type AND e.accountRef = :ref")
    Long ledgerBalance(LedgerEntry.AccountType type, String ref);

    List<LedgerEntry> findByJournalId(Long journalId);

    /** Newest entries on one ledger account (a wallet's CUSTOMER account). */
    List<LedgerEntry> findByAccountTypeAndAccountRefOrderByCreatedAtDescIdDesc(
            LedgerEntry.AccountType accountType, String accountRef, Pageable pageable);
}
