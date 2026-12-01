package com.nfcwallet.ledger;

import jakarta.persistence.*;
import lombok.*;

import java.time.LocalDateTime;

@Entity
@Table(name = "journals")
@Getter @Setter @NoArgsConstructor @AllArgsConstructor @Builder
public class Journal {
    @Id @GeneratedValue(strategy = GenerationType.IDENTITY)
    private Long id;

    @Column(name = "idempotency_key", nullable = false, unique = true, length = 64)
    private String idempotencyKey;

    @Enumerated(EnumType.STRING)
    @Column(nullable = false, length = 20)
    private Type type;

    @Enumerated(EnumType.STRING)
    @Column(nullable = false, length = 10)
    private Channel channel;

    @Column(name = "merchant_id")
    private Long merchantId;

    @Column(name = "device_id")
    private Long deviceId;

    @Column(name = "created_by")
    private Long createdBy;

    @Column(name = "created_at", nullable = false)
    private LocalDateTime createdAt;

    public enum Type { RECHARGE, PAYMENT, OFFLINE_PAYMENT, REFUND, ADJUSTMENT }
    public enum Channel { NFC, QR, CASH, MOCK_UPI, OFFLINE, SYSTEM }
}
