-- =====================================================================
-- IPE finance module: integrity tests
-- Owner: Jyotish Kumar
-- Run with tests/finance/run_finance_tests.sh (uses a throwaway database).
-- Builds its own minimal fixtures; does not depend on seed data.
-- Prints one row per test and a final PASS/FAIL summary.
-- =====================================================================

DROP TABLE IF EXISTS test_result;
CREATE TABLE test_result (
    test_no  INT AUTO_INCREMENT PRIMARY KEY,
    name     VARCHAR(120) NOT NULL,
    passed   BOOLEAN      NOT NULL,
    detail   VARCHAR(255) NULL
);

DROP PROCEDURE IF EXISTS t_assert;
DROP PROCEDURE IF EXISTS t_expect_error;

DELIMITER $$
CREATE PROCEDURE t_assert(IN p_name VARCHAR(120), IN p_ok BOOLEAN, IN p_detail VARCHAR(255))
BEGIN
    INSERT INTO test_result (name, passed, detail) VALUES (p_name, COALESCE(p_ok, FALSE), p_detail);
END$$

-- Runs p_sql; passes only if it fails with a message containing p_expect.
CREATE PROCEDURE t_expect_error(IN p_name VARCHAR(120), IN p_sql TEXT, IN p_expect VARCHAR(200))
BEGIN
    DECLARE v_msg  TEXT DEFAULT NULL;
    DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT;

    SET @t_sql = p_sql;
    PREPARE t_stmt FROM @t_sql;
    EXECUTE t_stmt;
    DEALLOCATE PREPARE t_stmt;

    CALL t_assert(p_name, v_msg IS NOT NULL AND LOCATE(p_expect, v_msg) > 0,
                  COALESCE(LEFT(v_msg, 255), 'no error raised'));
END$$
DELIMITER ;

-- ---------------------------------------------------------------------
-- Fixtures
-- ---------------------------------------------------------------------
INSERT INTO potato_variety (variety_id, name, quality_specification) VALUES
  (1, 'Russet',      'Grade A, 60-90 mm, max 2% defects'),
  (2, 'Red Desiree', 'Grade A, 50-80 mm, red skin, max 3% defects');
INSERT INTO warehouse (warehouse_id, name, location, capacity_kg) VALUES
  (1, 'Okara Cold Store', 'Okara, Punjab', 100000);

START TRANSACTION;
CALL sp_register_trader('Rana Farms',      'rana@farms.test',   'FARMER',     300000.00, @farmer,  @w_farmer);
CALL sp_register_trader('Spud Bistro',     'bistro@food.test',  'RESTAURANT', 100000.00, @bistro,  @w_bistro);
CALL sp_register_trader('Lahore Wholesale','lw@trade.test',     'WHOLESALER', 200000.00, @whole,   @w_whole);
CALL sp_register_trader('Cheap Spuds',     'cheap@farms.test',  'FARMER',      50000.00, @cheap,   @w_cheap);
COMMIT;

INSERT INTO inventory_lot (owner_id, variety_id, warehouse_id, available_kg, reserved_kg)
VALUES (@farmer, 1, 1, 1000, 0);
SET @farmer_lot = LAST_INSERT_ID();
INSERT INTO inventory_lot (owner_id, variety_id, warehouse_id, available_kg, reserved_kg)
VALUES (@cheap, 1, 1, 600, 0);
SET @cheap_lot = LAST_INSERT_ID();

-- ---------------------------------------------------------------------
-- T1-T4  Registration and wallets
-- ---------------------------------------------------------------------
CALL t_assert('T01 register creates one wallet per trader',
     (SELECT COUNT(*) FROM wallet) = 4 AND (SELECT COUNT(DISTINCT trader_id) FROM wallet) = 4, NULL);

CALL t_assert('T02 new wallet: available = opening, reserved = 0',
     (SELECT available_balance = 100000 AND reserved_balance = 0 AND opening_balance = 100000
        FROM wallet WHERE wallet_id = @w_bistro), NULL);

CALL t_expect_error('T03 second wallet for same trader rejected',
     CONCAT('CALL sp_open_wallet(', @bistro, ', 10, @x)'), 'already has a wallet');

CALL t_expect_error('T04 negative opening balance rejected',
     "CALL sp_register_trader('Bad','bad@x.test','FARMER',-1,@a,@b)", 'opening balance');
-- T04 inserted a trader row before failing; the contract says the caller
-- rolls back. Clean it up here the same way a caller would.
DELETE FROM trader WHERE contact = 'bad@x.test';

-- ---------------------------------------------------------------------
-- T5-T9  Reservations
-- ---------------------------------------------------------------------
-- Great Spud Crash, step 1: farmer lists 500 kg @ 80, restaurant bids 200 kg @ 85
START TRANSACTION;
INSERT INTO market_order (trader_id, variety_id, lot_id, side, limit_price, original_kg, remaining_kg)
VALUES (@farmer, 1, @farmer_lot, 'SELL', 80.00, 500, 500);
SET @sell1 = LAST_INSERT_ID();
UPDATE inventory_lot SET available_kg = available_kg - 500, reserved_kg = reserved_kg + 500 WHERE lot_id = @farmer_lot;

INSERT INTO market_order (trader_id, variety_id, side, limit_price, original_kg, remaining_kg)
VALUES (@bistro, 1, 'BUY', 85.00, 200, 200);
SET @buy1 = LAST_INSERT_ID();
CALL sp_reserve_funds(@bistro, 200 * 85.00);
COMMIT;

CALL t_assert('T05 reserve moves funds available -> reserved',
     (SELECT available_balance = 83000 AND reserved_balance = 17000 FROM wallet WHERE wallet_id = @w_bistro), NULL);

CALL t_assert('T06 reserve does not change wallet total',
     (SELECT available_balance + reserved_balance = 100000 FROM wallet WHERE wallet_id = @w_bistro), NULL);

CALL t_expect_error('T07 reservation beyond available funds rejected',
     CONCAT('CALL sp_reserve_funds(', @bistro, ', 83000.01)'), 'insufficient available funds');

CALL t_expect_error('T08 non-positive reservation rejected',
     CONCAT('CALL sp_reserve_funds(', @bistro, ', 0)'), 'must be positive');

CALL t_expect_error('T09 release beyond reserved funds rejected',
     CONCAT('CALL sp_release_funds(', @bistro, ', 17000.01)'), 'exceeds reserved');

CALL t_assert('T10 failed reservation calls left balances unchanged',
     (SELECT available_balance = 83000 AND reserved_balance = 17000 FROM wallet WHERE wallet_id = @w_bistro), NULL);

-- ---------------------------------------------------------------------
-- T11-T15  Settlement: full fill at the seller's price (200 kg @ 80)
-- ---------------------------------------------------------------------
START TRANSACTION;
INSERT INTO trade (buy_order_id, sell_order_id, execution_price, quantity_kg, executed_at)
VALUES (@buy1, @sell1, 80.00, 200, '2026-12-01 10:00:00');
SET @trade1 = LAST_INSERT_ID();
CALL sp_settle_trade_funds(@trade1);
-- order and stock updates belong to Ali and Hassan; simulated here
UPDATE market_order SET remaining_kg = 0,   status = 'FILLED'           WHERE order_id = @buy1;
UPDATE market_order SET remaining_kg = 300, status = 'PARTIALLY_FILLED' WHERE order_id = @sell1;
COMMIT;

CALL t_assert('T11 buyer debited 16000 and refunded 1000 price improvement',
     (SELECT available_balance = 84000 AND reserved_balance = 0 FROM wallet WHERE wallet_id = @w_bistro), NULL);

CALL t_assert('T12 seller credited 16000',
     (SELECT available_balance = 316000 FROM wallet WHERE wallet_id = @w_farmer), NULL);

CALL t_assert('T13 exactly one DEBIT and one CREDIT of 16000',
     (SELECT COUNT(*) = 2 AND SUM(amount) = 32000
             AND SUM(entry_type = 'DEBIT') = 1 AND SUM(entry_type = 'CREDIT') = 1
        FROM ledger_entry WHERE trade_id = @trade1), NULL);

CALL t_assert('T14 debit is on buyer wallet, credit on seller wallet',
     (SELECT is_balanced FROM v_trade_settlement WHERE trade_id = @trade1) = 1, NULL);

CALL t_expect_error('T15 settling the same trade twice rejected',
     CONCAT('CALL sp_settle_trade_funds(', @trade1, ')'), 'already has ledger postings');

-- ---------------------------------------------------------------------
-- T16-T17  Partial fill: wholesaler bids 500 @ 90, fills 300 @ 80
-- ---------------------------------------------------------------------
START TRANSACTION;
INSERT INTO market_order (trader_id, variety_id, side, limit_price, original_kg, remaining_kg)
VALUES (@whole, 1, 'BUY', 90.00, 500, 500);
SET @buy2 = LAST_INSERT_ID();
CALL sp_reserve_funds(@whole, 500 * 90.00);
COMMIT;

START TRANSACTION;
INSERT INTO trade (buy_order_id, sell_order_id, execution_price, quantity_kg, executed_at)
VALUES (@buy2, @sell1, 80.00, 300, '2026-12-01 11:00:00');
SET @trade2 = LAST_INSERT_ID();
CALL sp_settle_trade_funds(@trade2);
UPDATE market_order SET remaining_kg = 200, status = 'PARTIALLY_FILLED' WHERE order_id = @buy2;
UPDATE market_order SET remaining_kg = 0,   status = 'FILLED'           WHERE order_id = @sell1;
COMMIT;

CALL t_assert('T16 partial fill releases only the filled reservation',
     (SELECT reserved_balance = 18000 AND available_balance = 158000
        FROM wallet WHERE wallet_id = @w_whole), '200 kg x 90 still reserved; 155000 + 3000 refund');

CALL t_assert('T17 reserved funds match open buy orders for every wallet',
     (SELECT COUNT(*) FROM v_reservation_check WHERE reservation_gap <> 0) = 0, NULL);

-- ---------------------------------------------------------------------
-- T18-T22  Rejected settlements roll back atomically
-- ---------------------------------------------------------------------
SET @before = (SELECT SUM(available_balance) * 1000 + SUM(reserved_balance) FROM wallet);
SET @trades_before = (SELECT COUNT(*) FROM trade);

-- execution price above the buy limit (90)
START TRANSACTION;
INSERT INTO market_order (trader_id, variety_id, lot_id, side, limit_price, original_kg, remaining_kg)
VALUES (@cheap, 1, @cheap_lot, 'SELL', 30.00, 500, 500);
SET @sell2 = LAST_INSERT_ID();
INSERT INTO trade (buy_order_id, sell_order_id, execution_price, quantity_kg)
VALUES (@buy2, @sell2, 95.00, 100);
SET @bad_trade = LAST_INSERT_ID();
CALL t_expect_error('tmp', CONCAT('CALL sp_settle_trade_funds(', @bad_trade, ')'), 'outside order limits');
-- test_result rows written inside a rolled-back transaction vanish, so keep the verdict in a variable
SET @ok18 = (SELECT passed FROM test_result WHERE name = 'tmp' ORDER BY test_no DESC LIMIT 1);
ROLLBACK;

CALL t_assert('T18 execution price outside limits rejected', @ok18 = 1, NULL);
CALL t_assert('T19a rollback removes the rejected trade row',
     (SELECT COUNT(*) FROM trade) = @trades_before, NULL);
CALL t_assert('T19b rollback leaves every wallet untouched',
     (SELECT SUM(available_balance) * 1000 + SUM(reserved_balance) FROM wallet) = @before, NULL);
CALL t_assert('T19c rollback leaves no orphan ledger entries',
     (SELECT COUNT(*) FROM ledger_entry WHERE trade_id NOT IN (SELECT trade_id FROM trade)) = 0, NULL);

-- buyer reservation does not cover the fill (order says 200 kg remain,
-- trade claims 300 kg)
START TRANSACTION;
INSERT INTO market_order (trader_id, variety_id, lot_id, side, limit_price, original_kg, remaining_kg)
VALUES (@cheap, 1, @cheap_lot, 'SELL', 30.00, 500, 500);
SET @sell3 = LAST_INSERT_ID();
INSERT INTO trade (buy_order_id, sell_order_id, execution_price, quantity_kg)
VALUES (@buy2, @sell3, 40.00, 300);
SET @bad_trade = LAST_INSERT_ID();
CALL t_expect_error('tmp', CONCAT('CALL sp_settle_trade_funds(', @bad_trade, ')'), 'reservation does not cover');
SET @ok20 = (SELECT passed FROM test_result WHERE name = 'tmp' ORDER BY test_no DESC LIMIT 1);
ROLLBACK;
CALL t_assert('T20 fill larger than buyer reservation rejected', @ok20 = 1, NULL);

-- two BUY orders cannot settle against each other
START TRANSACTION;
INSERT INTO market_order (trader_id, variety_id, side, limit_price, original_kg, remaining_kg)
VALUES (@bistro, 1, 'BUY', 50.00, 10, 10);
SET @buy_x = LAST_INSERT_ID();
INSERT INTO trade (buy_order_id, sell_order_id, execution_price, quantity_kg)
VALUES (@buy2, @buy_x, 50.00, 10);
SET @bad_trade = LAST_INSERT_ID();
CALL t_expect_error('tmp', CONCAT('CALL sp_settle_trade_funds(', @bad_trade, ')'), 'not BUY/SELL');
SET @ok21 = (SELECT passed FROM test_result WHERE name = 'tmp' ORDER BY test_no DESC LIMIT 1);
ROLLBACK;
CALL t_assert('T21 BUY vs BUY trade rejected', @ok21 = 1, NULL);

-- self-trade: farmer buys from own sell order
START TRANSACTION;
INSERT INTO market_order (trader_id, variety_id, side, limit_price, original_kg, remaining_kg)
VALUES (@cheap, 1, 'BUY', 40.00, 10, 10);
SET @buy_self = LAST_INSERT_ID();
INSERT INTO market_order (trader_id, variety_id, lot_id, side, limit_price, original_kg, remaining_kg)
VALUES (@cheap, 1, @cheap_lot, 'SELL', 30.00, 10, 10);
SET @sell_self = LAST_INSERT_ID();
INSERT INTO trade (buy_order_id, sell_order_id, execution_price, quantity_kg)
VALUES (@buy_self, @sell_self, 35.00, 10);
SET @bad_trade = LAST_INSERT_ID();
CALL t_expect_error('tmp', CONCAT('CALL sp_settle_trade_funds(', @bad_trade, ')'), 'self-trade');
SET @ok22 = (SELECT passed FROM test_result WHERE name = 'tmp' ORDER BY test_no DESC LIMIT 1);
ROLLBACK;
CALL t_assert('T22 self-trade rejected', @ok22 = 1, NULL);

-- ---------------------------------------------------------------------
-- T23-T28  Constraints and triggers
-- ---------------------------------------------------------------------
CALL t_expect_error('T23 ledger entries cannot be updated',
     'UPDATE ledger_entry SET amount = 1 WHERE entry_id = 1', 'immutable');

CALL t_expect_error('T24 ledger entries cannot be deleted',
     'DELETE FROM ledger_entry WHERE entry_id = 1', 'cannot be deleted');

CALL t_expect_error('T25 wallet opening balance is fixed',
     CONCAT('UPDATE wallet SET opening_balance = 1 WHERE wallet_id = ', @w_bistro), 'opening balance cannot change');

CALL t_expect_error('T26 wallet cannot change owner',
     CONCAT('UPDATE wallet SET trader_id = ', @cheap, ' WHERE wallet_id = ', @w_bistro), 'owner cannot change');

CALL t_expect_error('T27 negative available balance blocked by CHECK',
     CONCAT('UPDATE wallet SET available_balance = -1 WHERE wallet_id = ', @w_bistro), 'ck_wallet_available');

CALL t_expect_error('T28 BUY order with a lot blocked by CHECK',
     CONCAT('INSERT INTO market_order (trader_id, variety_id, lot_id, side, limit_price, original_kg, remaining_kg) VALUES (',
            @bistro, ', 1, ', @farmer_lot, ", 'BUY', 10, 5, 5)"), 'ck_order_side_lot');

CALL t_expect_error('T29 duplicate DEBIT for one trade blocked by unique key',
     CONCAT("INSERT INTO ledger_entry (wallet_id, trade_id, entry_type, amount) VALUES (",
            @w_bistro, ', ', @trade1, ", 'DEBIT', 1)"), 'uk_ledger_trade_type');

CALL t_expect_error('T30 FILLED status with remaining kg blocked by CHECK',
     CONCAT("UPDATE market_order SET status = 'FILLED' WHERE order_id = ", @buy2), 'ck_order_filled');

-- ---------------------------------------------------------------------
-- T31-T34  Reconciliation and reporting
-- ---------------------------------------------------------------------
-- Great Spud Crash, step 2: cheap seller lists @ 30, bistro buys 500 kg
START TRANSACTION;
INSERT INTO market_order (trader_id, variety_id, lot_id, side, limit_price, original_kg, remaining_kg)
VALUES (@cheap, 1, @cheap_lot, 'SELL', 30.00, 500, 500);
SET @sell4 = LAST_INSERT_ID();
INSERT INTO market_order (trader_id, variety_id, side, limit_price, original_kg, remaining_kg)
VALUES (@bistro, 1, 'BUY', 30.00, 500, 500);
SET @buy4 = LAST_INSERT_ID();
CALL sp_reserve_funds(@bistro, 500 * 30.00);
INSERT INTO trade (buy_order_id, sell_order_id, execution_price, quantity_kg, executed_at)
VALUES (@buy4, @sell4, 30.00, 500, '2026-12-01 12:00:00');
SET @trade3 = LAST_INSERT_ID();
CALL sp_settle_trade_funds(@trade3);
UPDATE market_order SET remaining_kg = 0, status = 'FILLED' WHERE order_id IN (@buy4, @sell4);
COMMIT;

CALL t_assert('T31 every wallet reconciles with its ledger',
     (SELECT COUNT(*) FROM v_wallet_summary WHERE is_reconciled = 0) = 0, NULL);

CALL t_assert('T32 total money in the market is conserved',
     (SELECT SUM(available_balance + reserved_balance) = SUM(opening_balance) FROM wallet), NULL);

CALL t_assert('T33 fn_wallet_ledger_balance matches stored total',
     fn_wallet_ledger_balance(@w_bistro) =
     (SELECT available_balance + reserved_balance FROM wallet WHERE wallet_id = @w_bistro),
     CONCAT('ledger says ', fn_wallet_ledger_balance(@w_bistro)));

CALL t_assert('T34 crash trade shows -62.5% versus previous trade',
     (SELECT ROUND(100 * (t3.execution_price - t2.execution_price) / t2.execution_price, 2)
        FROM trade t3, trade t2 WHERE t3.trade_id = @trade3 AND t2.trade_id = @trade2) = -62.50, NULL);

CALL t_assert('T35 all settled trades are balanced',
     (SELECT COUNT(*) FROM v_trade_settlement WHERE NOT is_balanced) = 0, NULL);

-- ---------------------------------------------------------------------
-- Report
-- ---------------------------------------------------------------------
DELETE FROM test_result WHERE name = 'tmp';

SELECT test_no, IF(passed, 'PASS', 'FAIL') AS result, name, detail
  FROM test_result ORDER BY test_no;

SELECT CONCAT(SUM(passed), '/', COUNT(*), ' passed') AS summary,
       IF(SUM(NOT passed) = 0, 'ALL PASS', 'FAILURES') AS status
  FROM test_result;
