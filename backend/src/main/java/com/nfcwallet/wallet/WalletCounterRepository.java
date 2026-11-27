package com.nfcwallet.wallet;

import org.springframework.data.jpa.repository.JpaRepository;

public interface WalletCounterRepository extends JpaRepository<WalletCounter, Long> {

    boolean existsByWalletIdAndCounter(Long walletId, Integer counter);
}
