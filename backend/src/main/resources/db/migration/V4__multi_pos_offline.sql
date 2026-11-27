-- V4: multi-POS offline support.
--
-- The offline counters live ON the card, so any POS can spend them, but the
-- sync side used to require a STRICT counter+1 sequence per wallet:
--   * an item from a second POS was stuck in REJECTED_COUNTER_GAP until the
--     first POS synced (deadlock when that queue was lost), and
--   * an item whose counter was lower than the server's mirror FROZE the
--     wallet, which is how perfectly good cards ended up "frozen / inactive".
--
-- wallet_counters records every tag counter that an OFFLINE transaction has
-- actually consumed. A counter can be spent once, so the sync can now:
--   * accept items in ANY order (early or late relative to the server mirror),
--     which is what makes "5 offline transactions from ANY POS" work; and
--   * still detect a real replay/rollback (a card image restored or cloned,
--     whose items reuse already-spent counters).
CREATE TABLE wallet_counters (
    id      BIGINT AUTO_INCREMENT PRIMARY KEY,
    wallet_id BIGINT NOT NULL,
    counter INT NOT NULL,
    used_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    CONSTRAINT fk_wc_wallet FOREIGN KEY (wallet_id) REFERENCES wallets(id),
    CONSTRAINT uk_wc_wallet_counter UNIQUE (wallet_id, counter)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Backfill the counters of offline transactions already applied, so rollback
-- detection keeps working for history that predates this migration.
INSERT INTO wallet_counters (wallet_id, counter, used_at)
SELECT wallet_id, tag_counter, MIN(created_at)
FROM payment_txns
WHERE offline = TRUE AND tag_counter IS NOT NULL
GROUP BY wallet_id, tag_counter;
