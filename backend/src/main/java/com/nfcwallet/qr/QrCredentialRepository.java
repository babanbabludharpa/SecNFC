package com.nfcwallet.qr;

import org.springframework.data.jpa.repository.JpaRepository;

import java.util.Optional;

public interface QrCredentialRepository extends JpaRepository<QrCredential, Long> {

    Optional<QrCredential> findByQrId(String qrId);

    Optional<QrCredential> findByWalletId(Long walletId);
}
