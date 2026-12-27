-- IPE finance tests
-- Owner: Jyotish Kumar
-- Run on an EMPTY database after loading the schema and finance files:
--   mysql -u root -p --force ipe_test < tests/finance/test_finance.sql
-- (--force lets the script keep going after the tests that are SUPPOSED to fail)
-- Compare each result with the "Expected" comment above it.

-- ---------- Setup ----------
INSERT INTO potato_variety (name, quality_specification) VALUES ('Russet', 'Grade A');
INSERT INTO warehouse (name, location, capacity_kg) VALUES ('Okara Cold Store', 'Okara', 100000);

CALL register_trader('Rana Farms',  'rana@test.com',   'FARMER',     300000);  -- trader 1
CALL register_trader('Spud Bistro', 'bistro@test.com', 'RESTAURANT', 100000);  -- trader 2
CALL register_trader('Cheap Spuds', 'cheap@test.com',  'FARMER',      50000);  -- trader 3

INSERT INTO inventory_lot (owner_id, variety_id, warehouse_id, available_kg) VALUES (1, 1, 1, 1000);  -- lot 1
INSERT INTO inventory_lot (owner_id, variety_id, warehouse_id, available_kg) VALUES (3, 1, 1, 1000);  -- lot 2

-- TEST 1: registering creates a wallet with the starting money
-- Expected: 3 rows, available = opening, reserved = 0
SELECT 'TEST 1' AS test, trader_id, opening_balance, available_balance, reserved_balance FROM wallet;

-- TEST 2: a trader cannot get a second wallet
-- Expected: ERROR Duplicate entry '2' for key 'wallet.trader_id'
INSERT INTO wallet (trader_id, opening_balance, available_balance) VALUES (2, 10, 10);

-- TEST 3: placing a BUY order reserves money
-- Bistro wants 200 kg at Rs 85 -> reserve 17,000
START TRANSACTION;
INSERT INTO market_order (trader_id, variety_id, side, limit_price, original_kg, remaining_kg)
VALUES (2, 1, 'BUY', 85, 200, 200);                                        -- order 1
CALL reserve_funds(2, 200 * 85);
COMMIT;
-- Expected: available 83000, reserved 17000 (total still 100000)
SELECT 'TEST 3' AS test, available_balance, reserved_balance FROM wallet WHERE trader_id = 2;

-- TEST 4: cannot reserve more money than you have
-- Expected: ERROR Not enough money in wallet
CALL reserve_funds(2, 90000);

-- TEST 5: cannot release more than is reserved
-- Expected: ERROR Cannot release more than is reserved
CALL release_funds(2, 20000);

-- TEST 6: settle a trade (Great Spud Crash, step 1)
-- Farmer sells 500 kg at Rs 80; Bistro buys 200 kg at Rs 80
START TRANSACTION;
INSERT INTO market_order (trader_id, variety_id, lot_id, side, limit_price, original_kg, remaining_kg)
VALUES (1, 1, 1, 'SELL', 80, 500, 500);                                    -- order 2
INSERT INTO trade (buy_order_id, sell_order_id, execution_price, quantity_kg)
VALUES (1, 2, 80, 200);                                                    -- trade 1
CALL settle_trade_money(1);
COMMIT;
-- Expected: Bistro available 84000 (paid 16000, got 1000 back), reserved 0
--           Farmer available 316000
SELECT 'TEST 6' AS test, trader_id, available_balance, reserved_balance FROM wallet WHERE trader_id IN (1, 2);
-- Expected: one DEBIT 16000 (wallet 2) and one CREDIT 16000 (wallet 1)
SELECT 'TEST 6' AS test, wallet_id, entry_type, amount FROM ledger_entry WHERE trade_id = 1;

-- TEST 7: a failed settlement is rolled back completely
-- Bistro has nothing reserved now, so this trade must fail
START TRANSACTION;
INSERT INTO trade (buy_order_id, sell_order_id, execution_price, quantity_kg)
VALUES (1, 2, 80, 100);
CALL settle_trade_money(LAST_INSERT_ID());   -- Expected: ERROR Buyer does not have enough reserved money
ROLLBACK;
-- Expected: still only 1 trade, wallets unchanged from TEST 6
SELECT 'TEST 7' AS test, COUNT(*) AS trades FROM trade;
SELECT 'TEST 7' AS test, trader_id, available_balance, reserved_balance FROM wallet WHERE trader_id IN (1, 2);

-- TEST 8: the ledger cannot be edited or deleted (triggers)
-- Expected: ERROR Ledger entries cannot be changed
UPDATE ledger_entry SET amount = 1 WHERE entry_id = 1;
-- Expected: ERROR Ledger entries cannot be deleted
DELETE FROM ledger_entry WHERE entry_id = 1;

-- TEST 9: a wallet balance can never go negative (CHECK constraint)
-- Expected: ERROR Check constraint ... is violated
UPDATE wallet SET available_balance = -1 WHERE trader_id = 2;

-- TEST 10: Great Spud Crash, step 2 - 500 kg sells at Rs 30
START TRANSACTION;
INSERT INTO market_order (trader_id, variety_id, lot_id, side, limit_price, original_kg, remaining_kg)
VALUES (3, 1, 2, 'SELL', 30, 500, 500);                                    -- order 3
INSERT INTO market_order (trader_id, variety_id, side, limit_price, original_kg, remaining_kg)
VALUES (2, 1, 'BUY', 30, 500, 500);                                        -- order 4
CALL reserve_funds(2, 500 * 30);
INSERT INTO trade (buy_order_id, sell_order_id, execution_price, quantity_kg)
VALUES (4, 3, 30, 500);
SET @crash_trade = LAST_INSERT_ID();   -- (not 2: the rolled-back trade in TEST 7 used up id 2)
CALL settle_trade_money(@crash_trade);
COMMIT;
-- Expected: price fell from 80 to 30 = -62.50 %
SELECT 'TEST 10' AS test,
       (SELECT execution_price FROM trade WHERE trade_id = 1) AS old_price,
       (SELECT execution_price FROM trade WHERE trade_id = @crash_trade) AS new_price,
       ROUND(((SELECT execution_price FROM trade WHERE trade_id = @crash_trade)
            - (SELECT execution_price FROM trade WHERE trade_id = 1))
            / (SELECT execution_price FROM trade WHERE trade_id = 1) * 100, 2) AS pct_change;

-- TEST 11: every wallet matches its ledger
-- Expected: money_now = money_by_ledger on every row
SELECT 'TEST 11' AS test, name, money_now, money_by_ledger FROM wallet_summary;

-- TEST 12: no money was created or destroyed
-- Expected: both numbers are 450000
SELECT 'TEST 12' AS test,
       SUM(opening_balance) AS money_at_start,
       SUM(available_balance + reserved_balance) AS money_now
FROM wallet;

-- TEST 13: bad amounts are rejected
-- Expected: ERROR Amount must be more than zero (twice)
CALL reserve_funds(2, 0);
CALL release_funds(2, -50);

-- TEST 14: a trader with no wallet can't reserve money
-- Expected: ERROR Trader has no wallet
CALL reserve_funds(999, 100);

-- TEST 15: negative starting money is rejected
-- Expected: ERROR Starting money cannot be negative
CALL register_trader('Bad Start', 'bad@test.com', 'FARMER', -1);

-- TEST 16: a missing trade, or one already paid, can't be settled
-- Expected: ERROR Trade not found, or buyer or seller has no wallet
CALL settle_trade_money(999);
-- Expected: ERROR Trade money already settled
CALL settle_trade_money(1);

-- TEST 17: shipments can be created and cancelled (values used by Hassan's module)
-- Expected: shipment status CANCELLED, events CREATED and CANCELLED
INSERT INTO shipment (trade_id, quantity_kg) VALUES (1, 50);
SET @ship = LAST_INSERT_ID();
INSERT INTO shipment_event (shipment_id, event_type) VALUES (@ship, 'CREATED'), (@ship, 'CANCELLED');
UPDATE shipment SET status = 'CANCELLED' WHERE shipment_id = @ship;
SELECT 'TEST 17' AS test, s.status, e.event_type
FROM shipment s JOIN shipment_event e ON e.shipment_id = s.shipment_id
WHERE s.shipment_id = @ship;

-- TEST 18: the failed calls above changed nothing
-- Expected: still 450000 / 450000, and no 'Bad Start' trader
SELECT 'TEST 18' AS test,
       SUM(opening_balance) AS money_at_start,
       SUM(available_balance + reserved_balance) AS money_now,
       (SELECT COUNT(*) FROM trader WHERE contact = 'bad@test.com') AS bad_traders
FROM wallet;
