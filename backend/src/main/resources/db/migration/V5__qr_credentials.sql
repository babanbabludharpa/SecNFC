-- V5: printed QR credentials.
--
-- A printed QR cannot carry mutable state (no counter, no balance, no offline
-- window), so it is NOT a bearer instrument the way the NFC tag is. What gets
-- printed is only an opaque, server-verifiable token:
--
--     NWQ1.<qrId (26-char base32, 128 random bits)>.<HMAC (26-char base32)>
--
-- The QR carries no wallet code, no customer name and no balance. The server
-- maps qrId -> wallet and the payment still needs the customer PIN, so a
-- photographed QR alone is useless.
--
-- One credential per wallet (UNIQUE wallet_id) mirrors tags.wallet_id: a
-- customer holds EITHER an NFC tag OR a printed QR, never both. The row is
-- reused when a QR is replaced (lost / damaged print), and the OLD qrId stops
-- resolving the moment a new one is issued.
CREATE TABLE qr_credentials (
    id            BIGINT AUTO_INCREMENT PRIMARY KEY,
    qr_id         VARCHAR(32) NOT NULL,
    wallet_id     BIGINT NOT NULL,
    status        VARCHAR(10) NOT NULL,
    token_version INT NOT NULL DEFAULT 1,
    issued_at     DATETIME(6) NOT NULL,
    revoked_at    DATETIME(6) NULL,
    print_count   INT NOT NULL DEFAULT 0,
    CONSTRAINT uk_qr_qr_id UNIQUE (qr_id),
    CONSTRAINT uk_qr_wallet UNIQUE (wallet_id),
    CONSTRAINT fk_qr_wallet FOREIGN KEY (wallet_id) REFERENCES wallets(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
