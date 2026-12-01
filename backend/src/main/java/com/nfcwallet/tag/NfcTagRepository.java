package com.nfcwallet.tag;

import org.springframework.data.jpa.repository.JpaRepository;

import java.util.Optional;

public interface NfcTagRepository extends JpaRepository<NfcTag, Long> {
    Optional<NfcTag> findByUid(String uid);
    Optional<NfcTag> findByWalletId(Long walletId);
}
