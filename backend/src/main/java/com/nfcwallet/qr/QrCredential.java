package com.nfcwallet.qr;

import jakarta.persistence.*;
import lombok.*;

import java.time.LocalDateTime;

/**
 * A printed QR credential: the physical (paper/plastic) card a customer carries
 * instead of an NFC tag.
 *
 * The row is keyed by {@code qrId} - 128 random bits rendered as 26 base32
 * characters. Only that id (plus its MAC) is printed; the wallet is resolved
 * server-side, so the printed surface reveals nothing about the customer.
 *
 * A wallet owns at most one row (wallet_id is UNIQUE), which is also what makes
 * "a customer has either a tag or a QR, never both" enforceable from both ends.
 */
@Entity
@Table(name = "qr_credentials")
@Getter @Setter @NoArgsConstructor @AllArgsConstructor @Builder
public class QrCredential {
    @Id @GeneratedValue(strategy = GenerationType.IDENTITY)
    private Long id;

    @Column(name = "qr_id", nullable = false, unique = true, length = 32)
    private String qrId;

    @Column(name = "wallet_id", nullable = false, unique = true)
    private Long walletId;

    @Enumerated(EnumType.STRING)
    @Column(nullable = false, length = 10)
    private Status status;

    @Column(name = "token_version", nullable = false)
    private Integer tokenVersion;

    @Column(name = "issued_at", nullable = false)
    private LocalDateTime issuedAt;

    @Column(name = "revoked_at")
    private LocalDateTime revokedAt;

    @Column(name = "print_count", nullable = false)
    private Integer printCount;

    /** LOST behaves like a lost tag: wallet frozen until a replacement QR is issued. */
    public enum Status { ACTIVE, REVOKED, LOST }
}
