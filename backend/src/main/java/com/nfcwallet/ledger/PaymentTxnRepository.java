package com.nfcwallet.ledger;

import org.springframework.data.domain.Pageable;
import org.springframework.data.jpa.repository.JpaRepository;

import java.util.List;
import java.util.Optional;

public interface PaymentTxnRepository extends JpaRepository<PaymentTxn, Long> {
    List<PaymentTxn> findByWalletIdOrderByCreatedAtDescIdDesc(Long walletId, Pageable pageable);

    /** The spend recorded for a journal (narration / offline flag), if any. */
    Optional<PaymentTxn> findByJournalId(Long journalId);
}
