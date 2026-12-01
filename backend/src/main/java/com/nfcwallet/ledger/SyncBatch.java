package com.nfcwallet.ledger;

import jakarta.persistence.*;
import lombok.*;

import java.time.LocalDateTime;

@Entity
@Table(name = "sync_batches")
@Getter @Setter @NoArgsConstructor @AllArgsConstructor @Builder
public class SyncBatch {
    @Id @GeneratedValue(strategy = GenerationType.IDENTITY)
    private Long id;

    @Column(name = "device_id", nullable = false)
    private Long deviceId;

    @Column(name = "received_at", nullable = false)
    private LocalDateTime receivedAt;

    @Column(name = "applied_count", nullable = false)
    private Integer appliedCount;

    @Column(name = "rejected_count", nullable = false)
    private Integer rejectedCount;
}
