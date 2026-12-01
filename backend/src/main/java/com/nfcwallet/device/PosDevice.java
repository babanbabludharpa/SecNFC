package com.nfcwallet.device;

import jakarta.persistence.*;
import lombok.*;

import java.time.LocalDateTime;

@Entity
@Table(name = "pos_devices")
@Getter @Setter @NoArgsConstructor @AllArgsConstructor @Builder
public class PosDevice {
    @Id @GeneratedValue(strategy = GenerationType.IDENTITY)
    private Long id;

    @Column(name = "merchant_id", nullable = false)
    private Long merchantId;

    @Column(nullable = false, length = 80)
    private String name;

    @Column(name = "public_key", nullable = false, length = 400)
    private String publicKey; // X509 base64, EC P-256

    @Enumerated(EnumType.STRING)
    @Column(nullable = false, length = 10)
    private Status status;

    @Column(name = "enrolled_at", nullable = false)
    private LocalDateTime enrolledAt;

    public enum Status { ACTIVE, REVOKED }
}
