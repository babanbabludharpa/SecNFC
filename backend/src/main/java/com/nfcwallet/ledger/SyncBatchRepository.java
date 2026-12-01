package com.nfcwallet.ledger;

import org.springframework.data.jpa.repository.JpaRepository;

public interface SyncBatchRepository extends JpaRepository<SyncBatch, Long> {
}
