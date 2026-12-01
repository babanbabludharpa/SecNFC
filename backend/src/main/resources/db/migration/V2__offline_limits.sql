-- V2: separate offline limits + offline transaction counter (design step: offline
-- spend rules must be enforced per-count as well as per-amount).
--
-- max_txn_offline_paise: per-transaction cap for OFFLINE payments (can differ from
--   the online max_txn_paise; usually tighter).
-- offline_txn_limit: how many offline transactions are allowed between syncs
--   (e.g. 5). offline_txn_count tracks how many were done since the last sync.
-- offline_spent_paise keeps its meaning: cumulative offline amount since last sync.

ALTER TABLE wallets ADD COLUMN max_txn_offline_paise BIGINT NOT NULL DEFAULT 50000;
ALTER TABLE wallets ADD COLUMN offline_txn_limit INT NOT NULL DEFAULT 5;
ALTER TABLE wallets ADD COLUMN offline_txn_count INT NOT NULL DEFAULT 0;

ALTER TABLE wallets ADD CONSTRAINT chk_offline_caps
    CHECK (max_txn_offline_paise > 0 AND offline_txn_limit >= 0);
