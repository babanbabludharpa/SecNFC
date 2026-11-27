package com.nfcwallet.wallet;

import jakarta.persistence.*;
import lombok.*;

import java.time.LocalDateTime;

/**
 * One tag counter consumed by an OFFLINE transaction.
 *
 * A card counter can legitimately be spent only once, and the card itself is
 * the global counter shared by every POS. Storing the spent counters lets the
 * sync accept items out of order (POS B syncing before POS A) without losing
 * replay/rollback detection (a restored or cloned card re-presents counters
 * that are already in this table).
 */
@Entity
@Table(name = "wallet_counters",
        uniqueConstraints = @UniqueConstraint(name = "uk_wc_wallet_counter",
                columnNames = {"wallet_id", "counter"}))
@Getter @Setter @NoArgsConstructor @AllArgsConstructor @Builder
public class WalletCounter {

    @Id
    @GeneratedValue(strategy = GenerationType.IDENTITY)
    private Long id;

    @Column(name = "wallet_id", nullable = false)
    private Long walletId;

    @Column(name = "counter", nullable = false)
    private Integer counter;

    @Column(name = "used_at", nullable = false)
    private LocalDateTime usedAt;
}
