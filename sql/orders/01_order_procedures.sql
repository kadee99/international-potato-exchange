-- International Potato Exchange (IPE) - Order Engine Procedures
-- Owner: Ali Rehan (feature/order-engine)
-- Target: MySQL 8 (InnoDB), strict SQL mode, UTC session time zone.
--
-- Load order:
--   1. sql/schema/01_schema.sql              (Jyotish)
--   2. sql/finance/01_wallet_ledger.sql      (Jyotish)
--   3. sql/inventory/inventory_logistics.sql (Hassan)
--   4. sql/orders/01_order_procedures.sql    (Ali - this file)
--   5. sql/settlement/01_settle_trade.sql    (Kareem)
--
-- Transaction policy (docs/TEAM.md):
--   NONE of the procedures in this file execute COMMIT or ROLLBACK.
--   The caller (Flask backend or Kareem's settle_trade) owns the transaction
--   so that all updates commit or roll back atomically.
--
-- Deterministic matching rule:
--   Price-Time Priority (FIFO) with resting (maker) order execution price.
--   - BUY matches resting SELL with variety match, trader_id <> buyer,
--     sell.limit_price <= buy.limit_price, ordered by:
--       limit_price ASC, placed_at ASC, order_id ASC
--   - SELL matches resting BUY with variety match, trader_id <> seller,
--     buy.limit_price >= sell.limit_price, ordered by:
--       limit_price DESC, placed_at ASC, order_id ASC
--   - Execution price = resting order's limit_price (the order with the
--     earlier (placed_at, order_id)), always within [sell_limit, buy_limit].
--
-- Lock acquisition order (matches sql/settlement/CONTRACT.md):
--   1. market_order rows (ascending order_id for multi-order ops)
--   2. wallet rows (ascending trader_id)
--   3. inventory_lot rows
--
-- Note on numeric validation:
--   DECIMAL(30,12) is used for input checks on kg/price so MySQL does not
--   silently truncate fractional inputs before our validation runs.

DROP PROCEDURE IF EXISTS apply_order_fill;
DROP PROCEDURE IF EXISTS place_buy_order;
DROP PROCEDURE IF EXISTS place_sell_order;
DROP PROCEDURE IF EXISTS cancel_order;
DROP PROCEDURE IF EXISTS find_compatible_matches;

DELIMITER //

-- ---------------------------------------------------------------------------
-- 1. apply_order_fill(order_id, kg)
--    Contract helper called by Kareem's settle_trade() inside a transaction.
--    Reduces remaining_kg and sets status to FILLED or PARTIALLY_FILLED.
--    Does NOT release any wallet or stock reservation (settlement owns those).
-- ---------------------------------------------------------------------------
CREATE PROCEDURE apply_order_fill(
    IN p_order_id INT,
    IN p_kg DECIMAL(30,12)
)
BEGIN
    DECLARE v_status VARCHAR(20);
    DECLARE v_remaining INT;
    DECLARE v_fill_kg INT;

    IF p_order_id IS NULL OR p_order_id <= 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'IPE-ORD: Valid order_id is required';
    END IF;

    IF p_kg IS NULL OR p_kg <= 0 OR p_kg <> FLOOR(p_kg) THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'IPE-ORD: Fill quantity must be a positive whole number of kg';
    END IF;

    IF p_kg > 2147483647 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'IPE-ORD: Fill quantity exceeds INT range';
    END IF;

    SET v_fill_kg = CAST(p_kg AS SIGNED);

    SELECT status, remaining_kg
      INTO v_status, v_remaining
      FROM market_order
     WHERE order_id = p_order_id
     FOR UPDATE;

    IF v_status IS NULL THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'IPE-ORD: Order not found';
    END IF;

    IF v_status NOT IN ('OPEN', 'PARTIALLY_FILLED') THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'IPE-ORD: Order is not open for fills';
    END IF;

    IF v_fill_kg > v_remaining THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'IPE-ORD: Fill quantity exceeds remaining order quantity';
    END IF;

    UPDATE market_order
       SET status = IF(v_remaining = v_fill_kg, 'FILLED', 'PARTIALLY_FILLED'),
           remaining_kg = v_remaining - v_fill_kg
     WHERE order_id = p_order_id
       AND status IN ('OPEN', 'PARTIALLY_FILLED')
       AND remaining_kg = v_remaining;

    IF ROW_COUNT() <> 1 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'IPE-ORD: Failed to apply order fill';
    END IF;
END //

-- ---------------------------------------------------------------------------
-- 2. place_buy_order(trader_id, variety_id, kg, limit_price, OUT order_id)
--    Validates inputs, reserves (kg * limit_price) via Jyotish's reserve_funds,
--    and inserts an OPEN BUY market_order with lot_id = NULL.
--    Caller must wrap in START TRANSACTION / COMMIT / ROLLBACK.
-- ---------------------------------------------------------------------------
CREATE PROCEDURE place_buy_order(
    IN p_trader_id INT,
    IN p_variety_id INT,
    IN p_kg DECIMAL(30,12),
    IN p_limit_price DECIMAL(30,12),
    OUT p_order_id INT
)
BEGIN
    DECLARE v_kg INT;
    DECLARE v_price DECIMAL(10,2);
    DECLARE v_reserve DECIMAL(12,2);
    DECLARE v_reserve_exact DECIMAL(30,12);
    DECLARE v_exists INT DEFAULT 0;

    SET p_order_id = NULL;

    IF p_trader_id IS NULL OR p_trader_id <= 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'IPE-ORD: Valid trader_id is required';
    END IF;

    IF p_variety_id IS NULL OR p_variety_id <= 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'IPE-ORD: Valid variety_id is required';
    END IF;

    IF p_kg IS NULL OR p_kg <= 0 OR p_kg <> FLOOR(p_kg) OR p_kg > 2147483647 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'IPE-ORD: Order quantity must be a positive whole number of kg';
    END IF;

    IF p_limit_price IS NULL OR p_limit_price <= 0
       OR p_limit_price <> ROUND(p_limit_price, 2)
       OR p_limit_price > 99999999.99 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'IPE-ORD: Limit price must be positive with at most 2 decimal places';
    END IF;

    SET v_kg = CAST(p_kg AS SIGNED);
    SET v_price = CAST(p_limit_price AS DECIMAL(10,2));
    SET v_reserve_exact = p_kg * p_limit_price;

    IF v_reserve_exact > 9999999999.99 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'IPE-ORD: Order notional exceeds wallet DECIMAL(12,2) limit';
    END IF;

    SET v_reserve = CAST(v_reserve_exact AS DECIMAL(12,2));

    SELECT COUNT(*) INTO v_exists FROM trader WHERE trader_id = p_trader_id;
    IF v_exists = 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'IPE-ORD: Trader not found';
    END IF;

    SELECT COUNT(*) INTO v_exists FROM potato_variety WHERE variety_id = p_variety_id;
    IF v_exists = 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'IPE-ORD: Potato variety not found';
    END IF;

    -- Locks buyer wallet row FOR UPDATE and checks available_balance >= v_reserve
    CALL reserve_funds(p_trader_id, v_reserve);

    INSERT INTO market_order (
        trader_id, variety_id, lot_id, side, status,
        limit_price, original_kg, remaining_kg
    ) VALUES (
        p_trader_id, p_variety_id, NULL, 'BUY', 'OPEN',
        v_price, v_kg, v_kg
    );

    SET p_order_id = LAST_INSERT_ID();
END //

-- ---------------------------------------------------------------------------
-- 3. place_sell_order(trader_id, variety_id, lot_id, kg, limit_price, OUT order_id)
--    Validates inputs, verifies seller owns the lot with matching variety,
--    reserves kg via Hassan's sp_reserve_stock, and inserts an OPEN SELL order.
--    Caller must wrap in START TRANSACTION / COMMIT / ROLLBACK.
-- ---------------------------------------------------------------------------
CREATE PROCEDURE place_sell_order(
    IN p_trader_id INT,
    IN p_variety_id INT,
    IN p_lot_id INT,
    IN p_kg DECIMAL(30,12),
    IN p_limit_price DECIMAL(30,12),
    OUT p_order_id INT
)
BEGIN
    DECLARE v_kg INT;
    DECLARE v_price DECIMAL(10,2);
    DECLARE v_exists INT DEFAULT 0;

    SET p_order_id = NULL;

    IF p_trader_id IS NULL OR p_trader_id <= 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'IPE-ORD: Valid trader_id is required';
    END IF;

    IF p_variety_id IS NULL OR p_variety_id <= 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'IPE-ORD: Valid variety_id is required';
    END IF;

    IF p_lot_id IS NULL OR p_lot_id <= 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'IPE-ORD: SELL order must reference a valid inventory lot_id';
    END IF;

    IF p_kg IS NULL OR p_kg <= 0 OR p_kg <> FLOOR(p_kg) OR p_kg > 2147483647 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'IPE-ORD: Order quantity must be a positive whole number of kg';
    END IF;

    IF p_limit_price IS NULL OR p_limit_price <= 0
       OR p_limit_price <> ROUND(p_limit_price, 2)
       OR p_limit_price > 99999999.99 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'IPE-ORD: Limit price must be positive with at most 2 decimal places';
    END IF;

    SET v_kg = CAST(p_kg AS SIGNED);
    SET v_price = CAST(p_limit_price AS DECIMAL(10,2));

    SELECT COUNT(*) INTO v_exists FROM trader WHERE trader_id = p_trader_id;
    IF v_exists = 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'IPE-ORD: Trader not found';
    END IF;

    SELECT COUNT(*) INTO v_exists FROM potato_variety WHERE variety_id = p_variety_id;
    IF v_exists = 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'IPE-ORD: Potato variety not found';
    END IF;

    -- Checks lot owner_id, variety_id, and available_kg >= v_kg atomically
    CALL sp_reserve_stock(p_lot_id, p_trader_id, p_variety_id, v_kg);

    INSERT INTO market_order (
        trader_id, variety_id, lot_id, side, status,
        limit_price, original_kg, remaining_kg
    ) VALUES (
        p_trader_id, p_variety_id, p_lot_id, 'SELL', 'OPEN',
        v_price, v_kg, v_kg
    );

    SET p_order_id = LAST_INSERT_ID();
END //

-- ---------------------------------------------------------------------------
-- 4. cancel_order(order_id, trader_id)
--    Cancels an OPEN or PARTIALLY_FILLED order and releases ONLY the unfilled
--    reservation (remaining_kg * limit_price for BUY, remaining_kg for SELL).
--    If p_trader_id is provided (non-NULL), enforces that the caller owns the order.
--    Lock order matches settle_trade: market_order FOR UPDATE -> wallet/lot.
--    Caller must wrap in START TRANSACTION / COMMIT / ROLLBACK.
-- ---------------------------------------------------------------------------
CREATE PROCEDURE cancel_order(
    IN p_order_id INT,
    IN p_trader_id INT
)
BEGIN
    DECLARE v_owner INT;
    DECLARE v_lot INT;
    DECLARE v_side VARCHAR(10);
    DECLARE v_status VARCHAR(20);
    DECLARE v_limit DECIMAL(10,2);
    DECLARE v_remaining INT;
    DECLARE v_release_amount DECIMAL(12,2);

    IF p_order_id IS NULL OR p_order_id <= 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'IPE-ORD: Valid order_id is required';
    END IF;

    SELECT trader_id, lot_id, side, status, limit_price, remaining_kg
      INTO v_owner, v_lot, v_side, v_status, v_limit, v_remaining
      FROM market_order
     WHERE order_id = p_order_id
     FOR UPDATE;

    IF v_owner IS NULL THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'IPE-ORD: Order not found';
    END IF;

    IF p_trader_id IS NOT NULL AND v_owner <> p_trader_id THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'IPE-ORD: Trader does not own this order';
    END IF;

    IF v_status NOT IN ('OPEN', 'PARTIALLY_FILLED') THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'IPE-ORD: Only OPEN or PARTIALLY_FILLED orders can be cancelled';
    END IF;

    IF v_remaining <= 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'IPE-ORD: Order has no remaining quantity to cancel';
    END IF;

    IF v_side = 'BUY' THEN
        SET v_release_amount = v_remaining * v_limit;
        CALL release_funds(v_owner, v_release_amount);
    ELSE
        CALL sp_release_stock(v_lot, v_remaining);
    END IF;

    -- Keep remaining_kg unchanged so (original_kg - remaining_kg) always equals
    -- actual filled_kg, matching Bilal's seed data and Kareem's settlement_exceptions view.
    UPDATE market_order
       SET status = 'CANCELLED'
     WHERE order_id = p_order_id
       AND status IN ('OPEN', 'PARTIALLY_FILLED');

    IF ROW_COUNT() <> 1 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'IPE-ORD: Failed to cancel order';
    END IF;
END //

-- ---------------------------------------------------------------------------
-- 5. find_compatible_matches(order_id)
--    Read-only candidate finder for an OPEN or PARTIALLY_FILLED order.
--    Returns compatible resting opposite-side orders for the same variety
--    (excluding self-trades) in deterministic price-time priority order.
--    Execution price = resting (earlier placed_at, order_id) order's limit_price.
-- ---------------------------------------------------------------------------
CREATE PROCEDURE find_compatible_matches(IN p_order_id INT)
BEGIN
    DECLARE v_trader_id INT;
    DECLARE v_variety_id INT;
    DECLARE v_side VARCHAR(10);
    DECLARE v_status VARCHAR(20);
    DECLARE v_limit DECIMAL(10,2);
    DECLARE v_remaining INT;
    DECLARE v_placed_at DATETIME;

    SELECT trader_id, variety_id, side, status, limit_price, remaining_kg, placed_at
      INTO v_trader_id, v_variety_id, v_side, v_status, v_limit, v_remaining, v_placed_at
      FROM market_order
     WHERE order_id = p_order_id;

    IF v_trader_id IS NULL THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'IPE-ORD: Order not found';
    END IF;

    IF v_status NOT IN ('OPEN', 'PARTIALLY_FILLED') OR v_remaining <= 0 THEN
        -- Return an empty result set cleanly for closed orders
        SELECT
            CAST(NULL AS SIGNED) AS buy_order_id,
            CAST(NULL AS SIGNED) AS sell_order_id,
            CAST(NULL AS SIGNED) AS counter_order_id,
            CAST(NULL AS SIGNED) AS counter_trader_id,
            CAST(NULL AS CHAR(100)) AS counter_trader_name,
            CAST(NULL AS SIGNED) AS variety_id,
            CAST(NULL AS DECIMAL(10,2)) AS counter_limit_price,
            CAST(NULL AS SIGNED) AS counter_remaining_kg,
            CAST(NULL AS SIGNED) AS matchable_kg,
            CAST(NULL AS DECIMAL(10,2)) AS execution_price,
            CAST(NULL AS DATETIME) AS counter_placed_at
        WHERE 1 = 0;
    ELSEIF v_side = 'BUY' THEN
        SELECT
            p_order_id AS buy_order_id,
            o.order_id AS sell_order_id,
            o.order_id AS counter_order_id,
            o.trader_id AS counter_trader_id,
            t.name AS counter_trader_name,
            o.variety_id,
            o.limit_price AS counter_limit_price,
            o.remaining_kg AS counter_remaining_kg,
            LEAST(v_remaining, o.remaining_kg) AS matchable_kg,
            CASE
                WHEN o.placed_at < v_placed_at
                  OR (o.placed_at = v_placed_at AND o.order_id < p_order_id)
                THEN o.limit_price
                ELSE v_limit
            END AS execution_price,
            o.placed_at AS counter_placed_at
        FROM market_order o
        JOIN trader t ON t.trader_id = o.trader_id
        WHERE o.variety_id = v_variety_id
          AND o.side = 'SELL'
          AND o.status IN ('OPEN', 'PARTIALLY_FILLED')
          AND o.remaining_kg > 0
          AND o.trader_id <> v_trader_id
          AND o.limit_price <= v_limit
        ORDER BY o.limit_price ASC, o.placed_at ASC, o.order_id ASC;
    ELSE
        SELECT
            o.order_id AS buy_order_id,
            p_order_id AS sell_order_id,
            o.order_id AS counter_order_id,
            o.trader_id AS counter_trader_id,
            t.name AS counter_trader_name,
            o.variety_id,
            o.limit_price AS counter_limit_price,
            o.remaining_kg AS counter_remaining_kg,
            LEAST(v_remaining, o.remaining_kg) AS matchable_kg,
            CASE
                WHEN o.placed_at < v_placed_at
                  OR (o.placed_at = v_placed_at AND o.order_id < p_order_id)
                THEN o.limit_price
                ELSE v_limit
            END AS execution_price,
            o.placed_at AS counter_placed_at
        FROM market_order o
        JOIN trader t ON t.trader_id = o.trader_id
        WHERE o.variety_id = v_variety_id
          AND o.side = 'BUY'
          AND o.status IN ('OPEN', 'PARTIALLY_FILLED')
          AND o.remaining_kg > 0
          AND o.trader_id <> v_trader_id
          AND o.limit_price >= v_limit
        ORDER BY o.limit_price DESC, o.placed_at ASC, o.order_id ASC;
    END IF;
END //

DELIMITER ;
