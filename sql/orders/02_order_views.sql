-- International Potato Exchange (IPE) - Order Engine Views
-- Owner: Ali Rehan (feature/order-engine)
-- Target: MySQL 8 (InnoDB)
-- Run after sql/schema/01_schema.sql.

-- 1. Active order book (all OPEN and PARTIALLY_FILLED orders)
--    Includes trader info, variety info, lot/warehouse info for SELL orders,
--    and remaining reserved simulated USD for BUY orders.
CREATE OR REPLACE VIEW v_open_order_book AS
SELECT
    o.order_id,
    o.variety_id,
    v.name AS variety_name,
    o.side,
    o.status,
    o.trader_id,
    t.name AS trader_name,
    t.role AS trader_role,
    o.lot_id,
    w.warehouse_id,
    w.name AS warehouse_name,
    o.limit_price,
    o.original_kg,
    o.remaining_kg,
    o.original_kg - o.remaining_kg AS filled_kg,
    CASE
        WHEN o.side = 'BUY' THEN ROUND(o.remaining_kg * o.limit_price, 2)
        ELSE 0.00
    END AS reserved_funds_amount,
    CASE
        WHEN o.side = 'SELL' THEN o.remaining_kg
        ELSE 0
    END AS reserved_stock_kg,
    o.placed_at
FROM market_order o
JOIN trader t ON t.trader_id = o.trader_id
JOIN potato_variety v ON v.variety_id = o.variety_id
LEFT JOIN inventory_lot l ON l.lot_id = o.lot_id
LEFT JOIN warehouse w ON w.warehouse_id = l.warehouse_id
WHERE o.status IN ('OPEN', 'PARTIALLY_FILLED')
  AND o.remaining_kg > 0;

-- 2. Aggregated order book depth by variety, side, and limit price
--    Powers bid/ask depth ladders on the trading interface.
CREATE OR REPLACE VIEW v_order_book_depth AS
SELECT
    o.variety_id,
    v.name AS variety_name,
    o.side,
    o.limit_price,
    COUNT(*) AS order_count,
    SUM(o.remaining_kg) AS total_remaining_kg,
    ROUND(SUM(o.remaining_kg * o.limit_price), 2) AS total_notional,
    MIN(o.placed_at) AS oldest_order_at
FROM market_order o
JOIN potato_variety v ON v.variety_id = o.variety_id
WHERE o.status IN ('OPEN', 'PARTIALLY_FILLED')
  AND o.remaining_kg > 0
GROUP BY o.variety_id, v.name, o.side, o.limit_price;

-- 3. Order lifecycle & fill summary (one row per order)
--    Uses a UNION ALL subquery so trade aggregation never duplicates rows.
CREATE OR REPLACE VIEW v_order_lifecycle AS
SELECT
    o.order_id,
    o.trader_id,
    t.name AS trader_name,
    t.role AS trader_role,
    o.variety_id,
    v.name AS variety_name,
    o.lot_id,
    o.side,
    o.status,
    o.limit_price,
    o.original_kg,
    o.remaining_kg,
    COALESCE(f.filled_kg, 0) AS filled_kg,
    CASE
        WHEN o.status = 'CANCELLED' THEN o.remaining_kg
        ELSE 0
    END AS cancelled_kg,
    COALESCE(f.trade_count, 0) AS trade_count,
    f.avg_execution_price,
    COALESCE(f.traded_value, 0.00) AS traded_value,
    ROUND(100.0 * COALESCE(f.filled_kg, 0) / o.original_kg, 2) AS fill_pct,
    o.placed_at,
    f.last_fill_at
FROM market_order o
JOIN trader t ON t.trader_id = o.trader_id
JOIN potato_variety v ON v.variety_id = o.variety_id
LEFT JOIN (
    SELECT
        order_id,
        COUNT(*) AS trade_count,
        SUM(quantity_kg) AS filled_kg,
        ROUND(SUM(quantity_kg * execution_price) / SUM(quantity_kg), 2) AS avg_execution_price,
        ROUND(SUM(quantity_kg * execution_price), 2) AS traded_value,
        MAX(executed_at) AS last_fill_at
    FROM (
        SELECT buy_order_id AS order_id, quantity_kg, execution_price, executed_at FROM trade
        UNION ALL
        SELECT sell_order_id AS order_id, quantity_kg, execution_price, executed_at FROM trade
    ) fills
    GROUP BY order_id
) f ON f.order_id = o.order_id;
