-- NFC Wallet POC - initial schema
-- All money is BIGINT paise (1 rupee = 100 paise). Floats are never used for money.

CREATE TABLE merchants (
    id         BIGINT AUTO_INCREMENT PRIMARY KEY,
    name       VARCHAR(120) NOT NULL,
    code       VARCHAR(40)  NOT NULL UNIQUE,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE merchant_users (
    id            BIGINT AUTO_INCREMENT PRIMARY KEY,
    merchant_id   BIGINT NOT NULL,
    username      VARCHAR(60) NOT NULL UNIQUE,
    password_hash VARCHAR(100) NOT NULL,
    role          ENUM('ADMIN','CASHIER') NOT NULL DEFAULT 'CASHIER',
    status        ENUM('ACTIVE','DISABLED') NOT NULL DEFAULT 'ACTIVE',
    created_at    DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    CONSTRAINT fk_mu_merchant FOREIGN KEY (merchant_id) REFERENCES merchants(id),
    INDEX idx_mu_merchant (merchant_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE pos_devices (
    id          BIGINT AUTO_INCREMENT PRIMARY KEY,
    merchant_id BIGINT NOT NULL,
    name        VARCHAR(80) NOT NULL,
    public_key  VARCHAR(400) NOT NULL, -- X509 base64, EC P-256
    status      ENUM('ACTIVE','REVOKED') NOT NULL DEFAULT 'ACTIVE',
    enrolled_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    CONSTRAINT fk_pd_merchant FOREIGN KEY (merchant_id) REFERENCES merchants(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE customers (
    id            BIGINT AUTO_INCREMENT PRIMARY KEY,
    merchant_id   BIGINT NOT NULL, -- onboarding merchant
    name          VARCHAR(120) NOT NULL,
    phone         VARCHAR(15) NOT NULL UNIQUE,
    pin_hash      VARCHAR(100) NULL, -- required for QR deduct
    pin_failures  INT NOT NULL DEFAULT 0,
    locked_until  DATETIME(6) NULL,
    status        ENUM('ACTIVE','BLOCKED') NOT NULL DEFAULT 'ACTIVE',
    created_at    DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    CONSTRAINT fk_c_merchant FOREIGN KEY (merchant_id) REFERENCES merchants(id),
    INDEX idx_c_phone (phone),
    INDEX idx_c_name (name)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE wallets (
    id                  BIGINT AUTO_INCREMENT PRIMARY KEY,
    customer_id         BIGINT NOT NULL UNIQUE,
    code                CHAR(13) NOT NULL UNIQUE, -- public wallet code, printed as QR
    balance_paise       BIGINT NOT NULL DEFAULT 0,
    max_txn_paise       BIGINT NOT NULL DEFAULT 50000,   -- Rs 500 per transaction
    offline_cap_paise   BIGINT NOT NULL DEFAULT 50000,  -- Rs 500 cumulative offline exposure
    offline_spent_paise BIGINT NOT NULL DEFAULT 0,
    valid_until         DATETIME(6) NULL,
    status              ENUM('ACTIVE','FROZEN','CLOSED') NOT NULL DEFAULT 'ACTIVE',
    counter             INT NOT NULL DEFAULT 0, -- monotonic state version (rollback detection)
    created_at          DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    CONSTRAINT fk_w_customer FOREIGN KEY (customer_id) REFERENCES customers(id),
    CONSTRAINT chk_balance CHECK (balance_paise >= 0),
    CONSTRAINT chk_caps CHECK (max_txn_paise > 0 AND offline_cap_paise >= 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE tags (
    id          BIGINT AUTO_INCREMENT PRIMARY KEY,
    uid         VARCHAR(32) NOT NULL UNIQUE, -- hex UID of the physical tag (8 bytes for ICODE SLIX)
    wallet_id   BIGINT NOT NULL UNIQUE,
    key_version INT NOT NULL DEFAULT 1,
    status      ENUM('PENDING','ACTIVE','LOST','RETIRED') NOT NULL DEFAULT 'ACTIVE',
    issued_at   DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    CONSTRAINT fk_t_wallet FOREIGN KEY (wallet_id) REFERENCES wallets(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE journals (
    id              BIGINT AUTO_INCREMENT PRIMARY KEY,
    idempotency_key VARCHAR(64) NOT NULL UNIQUE,
    type            ENUM('RECHARGE','PAYMENT','OFFLINE_PAYMENT','REFUND','ADJUSTMENT') NOT NULL,
    channel         ENUM('NFC','QR','CASH','MOCK_UPI','OFFLINE','SYSTEM') NOT NULL,
    merchant_id     BIGINT NULL,
    device_id       BIGINT NULL,
    created_by      BIGINT NULL,
    created_at      DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    CONSTRAINT fk_j_merchant FOREIGN KEY (merchant_id) REFERENCES merchants(id),
    CONSTRAINT fk_j_device FOREIGN KEY (device_id) REFERENCES pos_devices(id),
    CONSTRAINT fk_j_user FOREIGN KEY (created_by) REFERENCES merchant_users(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE ledger_entries (
    id           BIGINT AUTO_INCREMENT PRIMARY KEY,
    journal_id   BIGINT NOT NULL,
    account_type ENUM('CUSTOMER','MERCHANT','FLOAT') NOT NULL,
    account_ref  VARCHAR(40) NOT NULL,
    debit_paise  BIGINT NOT NULL DEFAULT 0,
    credit_paise BIGINT NOT NULL DEFAULT 0,
    created_at   DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    CONSTRAINT fk_le_journal FOREIGN KEY (journal_id) REFERENCES journals(id),
    CONSTRAINT chk_le_side CHECK ((debit_paise > 0 AND credit_paise = 0) OR (credit_paise > 0 AND debit_paise = 0)),
    INDEX idx_le_account (account_type, account_ref)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE payment_txns (
    id           BIGINT AUTO_INCREMENT PRIMARY KEY,
    journal_id   BIGINT NOT NULL UNIQUE,
    wallet_id    BIGINT NOT NULL,
    customer_id  BIGINT NOT NULL,
    merchant_id  BIGINT NOT NULL,
    amount_paise BIGINT NOT NULL,
    narration    VARCHAR(140) NULL,
    channel      ENUM('NFC','QR','OFFLINE') NOT NULL,
    tag_counter  INT NULL,
    device_id    BIGINT NULL,
    offline      BOOLEAN NOT NULL DEFAULT FALSE,
    created_at   DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    CONSTRAINT fk_pt_journal FOREIGN KEY (journal_id) REFERENCES journals(id),
    CONSTRAINT fk_pt_wallet FOREIGN KEY (wallet_id) REFERENCES wallets(id),
    CONSTRAINT fk_pt_customer FOREIGN KEY (customer_id) REFERENCES customers(id),
    CONSTRAINT fk_pt_merchant FOREIGN KEY (merchant_id) REFERENCES merchants(id),
    CONSTRAINT chk_pt_amount CHECK (amount_paise > 0),
    INDEX idx_pt_wallet_time (wallet_id, created_at DESC)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE sync_batches (
    id             BIGINT AUTO_INCREMENT PRIMARY KEY,
    device_id      BIGINT NOT NULL,
    received_at    DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    applied_count  INT NOT NULL DEFAULT 0,
    rejected_count INT NOT NULL DEFAULT 0,
    CONSTRAINT fk_sb_device FOREIGN KEY (device_id) REFERENCES pos_devices(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE refresh_tokens (
    id         BIGINT AUTO_INCREMENT PRIMARY KEY,
    user_id    BIGINT NOT NULL,
    token_hash CHAR(64) NOT NULL UNIQUE, -- sha256 hex
    expires_at DATETIME(6) NOT NULL,
    revoked    BOOLEAN NOT NULL DEFAULT FALSE,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    CONSTRAINT fk_rt_user FOREIGN KEY (user_id) REFERENCES merchant_users(id),
    INDEX idx_rt_user (user_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE audit_log (
    id         BIGINT AUTO_INCREMENT PRIMARY KEY,
    actor_type ENUM('USER','DEVICE','SYSTEM') NOT NULL,
    actor_id   VARCHAR(40) NULL,
    action     VARCHAR(60) NOT NULL,
    detail     VARCHAR(500) NULL,
    created_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
