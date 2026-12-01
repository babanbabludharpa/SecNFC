-- V3: fixes for the false-freeze sync bug + tightened offline caps.
--
-- 1) QR payments no longer advance the tag-state counter (code change in
--    WalletService.deduct); nothing to migrate here, but existing wallets that
--    were frozen by the old bug can be reactivated manually if desired.
-- 2) Offline exposure tightened to Rs 500 cumulative / 5 txns between syncs,
--    matching the merchant's policy. Existing rows are updated so a running
--    database picks up the new caps without a re-seed.

UPDATE wallets SET offline_cap_paise = 50000 WHERE offline_cap_paise > 50000;
UPDATE wallets SET offline_txn_limit = 5 WHERE offline_txn_limit > 5;
