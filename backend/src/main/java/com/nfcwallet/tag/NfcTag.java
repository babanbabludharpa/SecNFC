package com.nfcwallet.tag;

import jakarta.persistence.*;
import lombok.*;

import java.time.LocalDateTime;

@Entity
@Table(name = "tags")
@Getter @Setter @NoArgsConstructor @AllArgsConstructor @Builder
public class NfcTag {
    @Id @GeneratedValue(strategy = GenerationType.IDENTITY)
    private Long id;

    @Column(nullable = false, unique = true, length = 32)
    private String uid; // hex string, uppercase, no separators

    @Column(name = "wallet_id", nullable = false, unique = true)
    private Long walletId;

    @Column(name = "key_version", nullable = false)
    private Integer keyVersion;

    @Enumerated(EnumType.STRING)
    @Column(nullable = false, length = 10)
    private Status status;

    @Column(name = "issued_at", nullable = false)
    private LocalDateTime issuedAt;

    public enum Status { PENDING, ACTIVE, LOST, RETIRED }
}
