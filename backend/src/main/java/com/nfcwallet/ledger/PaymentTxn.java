package com.nfcwallet.ledger;

import jakarta.persistence.*;
import lombok.*;

import java.time.LocalDateTime;

@Entity
@Table(name = "payment_txns")
@Getter @Setter @NoArgsConstructor @AllArgsConstructor @Builder
public class PaymentTxn {
    @Id @GeneratedValue(strategy = GenerationType.IDENTITY)
    private Long id;

    @Column(name = "journal_id", nullable = false, unique = true)
    private Long journalId;

    @Column(name = "wallet_id", nullable = false)
    private Long walletId;

    @Column(name = "customer_id", nullable = false)
    private Long customerId;

    @Column(name = "merchant_id", nullable = false)
    private Long merchantId;

    @Column(name = "amount_paise", nullable = false)
    private Long amountPaise;

    @Column(length = 140)
    private String narration;

    @Enumerated(EnumType.STRING)
    @Column(nullable = false, length = 10)
    private Channel channel;

    @Column(name = "tag_counter")
    private Integer tagCounter;

    @Column(name = "device_id")
    private Long deviceId;

    @Column(nullable = false)
    private Boolean offline;

    @Column(name = "created_at", nullable = false)
    private LocalDateTime createdAt;

    public enum Channel { NFC, QR, OFFLINE }
}
