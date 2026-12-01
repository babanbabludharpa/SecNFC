package com.nfcwallet.wallet;

import jakarta.persistence.*;
import lombok.*;

import java.time.LocalDateTime;

@Entity
@Table(name = "wallets")
@Getter @Setter @NoArgsConstructor @AllArgsConstructor @Builder
public class Wallet {
    @Id @GeneratedValue(strategy = GenerationType.IDENTITY)
    private Long id;

    @Column(name = "customer_id", nullable = false, unique = true)
    private Long customerId;

    @Column(nullable = false, unique = true, length = 13)
    private String code;

    @Column(name = "balance_paise", nullable = false)
    private Long balancePaise;

    @Column(name = "max_txn_paise", nullable = false)
    private Long maxTxnPaise;

    @Column(name = "offline_cap_paise", nullable = false)
    private Long offlineCapPaise;

    @Column(name = "offline_spent_paise", nullable = false)
    private Long offlineSpentPaise;

    @Column(name = "max_txn_offline_paise", nullable = false)
    private Long maxTxnOfflinePaise;

    @Column(name = "offline_txn_limit", nullable = false)
    private Integer offlineTxnLimit;

    @Column(name = "offline_txn_count", nullable = false)
    private Integer offlineTxnCount;

    @Column(name = "valid_until")
    private LocalDateTime validUntil;

    @Enumerated(EnumType.STRING)
    @Column(nullable = false, length = 10)
    private Status status;

    @Column(nullable = false)
    private Integer counter;

    @Column(name = "created_at", nullable = false)
    private LocalDateTime createdAt;

    public enum Status { ACTIVE, FROZEN, CLOSED }
}
