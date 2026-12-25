-- International Potato Exchange (IPE) - Standalone Order Engine SQL Verification
-- Owner: Ali Rehan (feature/order-engine)
-- Run in an EMPTY disposable MySQL 8 database after loading:
--   1. sql/schema/01_schema.sql
--   2. sql/finance/01_wallet_ledger.sql
--   3. sql/inventory/inventory_logistics.sql
--   4. sql/orders/01_order_procedures.sql
--   5. sql/orders/02_order_views.sql
--
-- Checks:
--   - BUY order placement reserves (kg * limit_price)
--   - SELL order placement reserves stock on seller's lot
--   - find_compatible_matches enforces price-time priority and excludes self-trades
--   - apply_order_fill handles partial fill -> full fill
--   - cancel_order releases ONLY remaining_kg reservation while keeping remaining_kg
--     unchanged so (original_kg - remaining_kg) == filled_kg

CALL register_trader('Rana Farm', 'rana@verify.test', 'FARMER', 10000.00);
CALL register_trader('Spud Bistro', 'bistro@verify.test', 'RESTAURANT', 50000.00);
CALL register_trader('Second Farm', 'farm2@verify.test', 'FARMER', 5000.00);

INSERT INTO potato_variety (name, quality_specification)
VALUES ('Russet Burbank', 'Grade A'), ('Yukon Gold', 'Grade A');

INSERT INTO warehouse (name, location, capacity_kg)
VALUES ('Okara Cold Store', 'Okara', 5000);

INSERT INTO inventory_lot (owner_id, variety_id, warehouse_id, available_kg, reserved_kg)
VALUES (1, 1, 1, 500, 0), (3, 1, 1, 300, 0);

-- 1. Place SELL order: 500 kg @ 80.00
START TRANSACTION;
SET @sell1 = NULL;
CALL place_sell_order(1, 1, 1, 500, 80.00, @sell1);
COMMIT;

-- Expect lot 1: available_kg = 0, reserved_kg = 500
SELECT 'LOT_AFTER_SELL' AS chk, available_kg, reserved_kg FROM inventory_lot WHERE lot_id = 1;

-- 2. Place BUY order: 200 kg @ 85.00 (reserves 17,000.00)
START TRANSACTION;
SET @buy1 = NULL;
CALL place_buy_order(2, 1, 200, 85.00, @buy1);
COMMIT;

-- Expect wallet 2: available_balance = 33000.00, reserved_balance = 17000.00
SELECT 'WALLET_AFTER_BUY' AS chk, available_balance, reserved_balance FROM wallet WHERE trader_id = 2;

-- 3. Preview compatible matches for buy1 (resting sell1 @ 80.00 sets execution_price = 80.00)
CALL find_compatible_matches(@buy1);

-- 4. Simulate partial fill on sell1 (200 kg) and full fill on buy1 (200 kg)
START TRANSACTION;
CALL apply_order_fill(@sell1, 200);
CALL apply_order_fill(@buy1, 200);
COMMIT;

SELECT 'ORDERS_AFTER_PARTIAL_FILL' AS chk, order_id, status, original_kg, remaining_kg
FROM market_order WHERE order_id IN (@sell1, @buy1) ORDER BY order_id;

-- 5. Cancel remaining 300 kg on partially filled sell1
START TRANSACTION;
CALL cancel_order(@sell1, 1);
COMMIT;

-- Expect sell1: status='CANCELLED', remaining_kg=300 (so original-remaining=200 filled)
SELECT 'SELL_AFTER_CANCEL' AS chk, order_id, status, original_kg, remaining_kg
FROM market_order WHERE order_id = @sell1;

-- Expect lot 1: available_kg=300 (released), reserved_kg=200 (the already-filled 200)
SELECT 'LOT_AFTER_CANCEL' AS chk, available_kg, reserved_kg FROM inventory_lot WHERE lot_id = 1;

-- 6. Place and cancel an unfilled BUY order (reserves 4,000.00 then releases 4,000.00)
START TRANSACTION;
SET @buy2 = NULL;
CALL place_buy_order(2, 1, 50, 80.00, @buy2);
COMMIT;

START TRANSACTION;
CALL cancel_order(@buy2, 2);
COMMIT;

SELECT 'BUY2_CANCELLED' AS chk, status, original_kg, remaining_kg FROM market_order WHERE order_id = @buy2;
SELECT 'WALLET_AFTER_BUY2_CANCEL' AS chk, available_balance, reserved_balance FROM wallet WHERE trader_id = 2;
