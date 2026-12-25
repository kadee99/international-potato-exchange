-- International Potato Exchange (IPE) - Order Engine Queries
-- Owner: Ali Rehan (feature/order-engine)
-- Target: MySQL 8 (InnoDB)
-- Run after sql/schema/01_schema.sql, seed data, and sql/orders/02_order_views.sql.

-- ===========================================================================
-- Q1. Top-of-book best bid, best ask, spread, and crossing flag per variety
-- ===========================================================================
SELECT
    v.variety_id,
    v.name AS variety_name,
    b.best_bid,
    COALESCE(b.bid_depth_kg, 0) AS bid_depth_kg,
    a.best_ask,
    COALESCE(a.ask_depth_kg, 0) AS ask_depth_kg,
    CASE
        WHEN b.best_bid IS NOT NULL AND a.best_ask IS NOT NULL
        THEN ROUND(a.best_ask - b.best_bid, 2)
        ELSE NULL
    END AS spread,
    CASE
        WHEN b.best_bid IS NOT NULL AND a.best_ask IS NOT NULL AND b.best_bid >= a.best_ask
        THEN 'CROSSING'
        ELSE 'NORMAL'
    END AS book_state
FROM potato_variety v
LEFT JOIN (
    SELECT variety_id, MAX(limit_price) AS best_bid, SUM(remaining_kg) AS bid_depth_kg
    FROM market_order
    WHERE side = 'BUY' AND status IN ('OPEN', 'PARTIALLY_FILLED') AND remaining_kg > 0
    GROUP BY variety_id
) b ON b.variety_id = v.variety_id
LEFT JOIN (
    SELECT variety_id, MIN(limit_price) AS best_ask, SUM(remaining_kg) AS ask_depth_kg
    FROM market_order
    WHERE side = 'SELL' AND status IN ('OPEN', 'PARTIALLY_FILLED') AND remaining_kg > 0
    GROUP BY variety_id
) a ON a.variety_id = v.variety_id
ORDER BY v.variety_id;

-- ===========================================================================
-- Q2. All currently compatible crossing order pairs (self-trades excluded)
--     Computes deterministic execution_price = resting (maker) order price.
-- ===========================================================================
SELECT
    b.variety_id,
    v.name AS variety_name,
    b.order_id AS buy_order_id,
    bt.name AS buyer_name,
    b.limit_price AS buy_limit_price,
    b.remaining_kg AS buy_remaining_kg,
    s.order_id AS sell_order_id,
    st.name AS seller_name,
    s.limit_price AS sell_limit_price,
    s.remaining_kg AS sell_remaining_kg,
    LEAST(b.remaining_kg, s.remaining_kg) AS matchable_kg,
    CASE
        WHEN s.placed_at < b.placed_at
          OR (s.placed_at = b.placed_at AND s.order_id < b.order_id)
        THEN s.limit_price
        ELSE b.limit_price
    END AS execution_price,
    CASE
        WHEN s.placed_at < b.placed_at
          OR (s.placed_at = b.placed_at AND s.order_id < b.order_id)
        THEN 'SELL_RESTING'
        ELSE 'BUY_RESTING'
    END AS maker_side
FROM market_order b
JOIN market_order s
  ON s.variety_id = b.variety_id
 AND s.side = 'SELL'
 AND s.trader_id <> b.trader_id
 AND s.limit_price <= b.limit_price
JOIN potato_variety v ON v.variety_id = b.variety_id
JOIN trader bt ON bt.trader_id = b.trader_id
JOIN trader st ON st.trader_id = s.trader_id
WHERE b.side = 'BUY'
  AND b.status IN ('OPEN', 'PARTIALLY_FILLED')
  AND s.status IN ('OPEN', 'PARTIALLY_FILLED')
  AND b.remaining_kg > 0
  AND s.remaining_kg > 0
ORDER BY b.variety_id, execution_price, LEAST(b.placed_at, s.placed_at);

-- ===========================================================================
-- Q3. Latest traded price vs lowest resting ask (Great Spud Crash rule)
--     Verifies that a lower resting offer alone does not alter trade history.
-- ===========================================================================
WITH ranked_trades AS (
    SELECT
        b.variety_id,
        t.trade_id,
        t.execution_price,
        t.quantity_kg,
        t.executed_at,
        ROW_NUMBER() OVER (
            PARTITION BY b.variety_id
            ORDER BY t.executed_at DESC, t.trade_id DESC
        ) AS rn_desc
    FROM trade t
    JOIN market_order b ON b.order_id = t.buy_order_id
),
latest_trade AS (
    SELECT variety_id, trade_id, execution_price AS last_price, quantity_kg, executed_at
    FROM ranked_trades WHERE rn_desc = 1
),
prev_trade AS (
    SELECT variety_id, execution_price AS prev_price
    FROM ranked_trades WHERE rn_desc = 2
),
best_ask AS (
    SELECT variety_id, MIN(limit_price) AS lowest_open_ask
    FROM market_order
    WHERE side = 'SELL' AND status IN ('OPEN', 'PARTIALLY_FILLED') AND remaining_kg > 0
    GROUP BY variety_id
)
SELECT
    v.variety_id,
    v.name AS variety_name,
    lt.last_price,
    pt.prev_price,
    CASE
        WHEN pt.prev_price IS NOT NULL AND pt.prev_price > 0
        THEN ROUND(100.0 * (lt.last_price - pt.prev_price) / pt.prev_price, 2)
        ELSE NULL
    END AS last_price_change_pct,
    lt.executed_at AS last_traded_at,
    ba.lowest_open_ask,
    CASE
        WHEN ba.lowest_open_ask IS NOT NULL AND lt.last_price IS NOT NULL
         AND ba.lowest_open_ask < lt.last_price
        THEN 'LOWER_UNTRADED_OFFER_EXISTS'
        ELSE 'NO_LOWER_OFFER'
    END AS offer_signal
FROM potato_variety v
LEFT JOIN latest_trade lt ON lt.variety_id = v.variety_id
LEFT JOIN prev_trade pt ON pt.variety_id = v.variety_id
LEFT JOIN best_ask ba ON ba.variety_id = v.variety_id
ORDER BY v.variety_id;

-- ===========================================================================
-- Q4. Orders filled in multiple parts (partial fill execution analysis)
--     Shows slippage/price improvement vs limit price for each order.
-- ===========================================================================
SELECT
    ol.order_id,
    ol.trader_name,
    ol.variety_name,
    ol.side,
    ol.status,
    ol.limit_price,
    ol.original_kg,
    ol.filled_kg,
    ol.remaining_kg,
    ol.trade_count,
    ol.avg_execution_price,
    CASE
        WHEN ol.side = 'BUY'
        THEN ROUND((ol.limit_price - ol.avg_execution_price) * ol.filled_kg, 2)
        ELSE ROUND((ol.avg_execution_price - ol.limit_price) * ol.filled_kg, 2)
    END AS total_price_improvement
FROM v_order_lifecycle ol
WHERE ol.trade_count > 1
   OR ol.status = 'PARTIALLY_FILLED'
ORDER BY ol.trade_count DESC, ol.order_id ASC;

-- ===========================================================================
-- Q5. Cancelled orders & exact released reservations (full & partial cancels)
--     Confirms cancelled_kg equals original_kg - filled_kg.
-- ===========================================================================
SELECT
    ol.order_id,
    ol.trader_name,
    ol.variety_name,
    ol.side,
    ol.original_kg,
    ol.filled_kg,
    ol.cancelled_kg,
    ol.limit_price,
    CASE
        WHEN ol.side = 'BUY' THEN ROUND(ol.cancelled_kg * ol.limit_price, 2)
        ELSE 0.00
    END AS released_funds,
    CASE
        WHEN ol.side = 'SELL' THEN ol.cancelled_kg
        ELSE 0
    END AS released_stock_kg,
    CASE
        WHEN ol.filled_kg > 0 THEN 'PARTIAL_CANCEL'
        ELSE 'FULL_CANCEL'
    END AS cancel_type
FROM v_order_lifecycle ol
WHERE ol.status = 'CANCELLED'
ORDER BY ol.order_id;

-- ===========================================================================
-- Q6. Variety market summary: VWAP, range, volume, and trade count
-- ===========================================================================
SELECT
    v.variety_id,
    v.name AS variety_name,
    COUNT(t.trade_id) AS trade_count,
    COALESCE(SUM(t.quantity_kg), 0) AS total_volume_kg,
    ROUND(COALESCE(SUM(t.quantity_kg * t.execution_price), 0), 2) AS total_turnover,
    MIN(t.execution_price) AS low_price,
    MAX(t.execution_price) AS high_price,
    CASE
        WHEN SUM(t.quantity_kg) > 0
        THEN ROUND(SUM(t.quantity_kg * t.execution_price) / SUM(t.quantity_kg), 2)
        ELSE NULL
    END AS vwap
FROM potato_variety v
LEFT JOIN market_order b ON b.variety_id = v.variety_id AND b.side = 'BUY'
LEFT JOIN trade t ON t.buy_order_id = b.order_id
GROUP BY v.variety_id, v.name
ORDER BY total_volume_kg DESC, v.variety_id;

-- ===========================================================================
-- Q7. Trader order execution scorecard (fill rate, cancel rate, active orders)
-- ===========================================================================
SELECT
    t.trader_id,
    t.name,
    t.role,
    COUNT(o.order_id) AS total_orders,
    SUM(CASE WHEN o.status = 'FILLED' THEN 1 ELSE 0 END) AS filled_orders,
    SUM(CASE WHEN o.status = 'PARTIALLY_FILLED' THEN 1 ELSE 0 END) AS partially_filled_orders,
    SUM(CASE WHEN o.status = 'OPEN' THEN 1 ELSE 0 END) AS open_orders,
    SUM(CASE WHEN o.status = 'CANCELLED' THEN 1 ELSE 0 END) AS cancelled_orders,
    COALESCE(SUM(o.original_kg), 0) AS total_ordered_kg,
    COALESCE(SUM(o.original_kg - o.remaining_kg), 0) AS total_filled_kg,
    COALESCE(SUM(CASE WHEN o.status = 'CANCELLED' THEN o.remaining_kg ELSE 0 END), 0) AS total_cancelled_kg,
    CASE
        WHEN COUNT(o.order_id) > 0
        THEN ROUND(100.0 * SUM(CASE WHEN o.status = 'FILLED' THEN 1 ELSE 0 END) / COUNT(o.order_id), 2)
        ELSE 0.00
    END AS full_fill_rate_pct
FROM trader t
LEFT JOIN market_order o ON o.trader_id = t.trader_id
GROUP BY t.trader_id, t.name, t.role
ORDER BY total_orders DESC, t.trader_id;

-- ===========================================================================
-- Q8. Reservation audit for active orders vs wallet/lot stored balances
--     Flags any discrepancy caused by buggy order placement or cancellation.
-- ===========================================================================
SELECT
    'BUY_RESERVATION' AS check_type,
    t.trader_id AS entity_id,
    t.name AS entity_name,
    COALESCE(SUM(o.remaining_kg * o.limit_price), 0.00) AS expected_reserved,
    w.reserved_balance AS actual_reserved,
    ROUND(w.reserved_balance - COALESCE(SUM(o.remaining_kg * o.limit_price), 0.00), 2) AS variance
FROM trader t
JOIN wallet w ON w.trader_id = t.trader_id
LEFT JOIN market_order o
  ON o.trader_id = t.trader_id
 AND o.side = 'BUY'
 AND o.status IN ('OPEN', 'PARTIALLY_FILLED')
GROUP BY t.trader_id, t.name, w.reserved_balance
HAVING variance <> 0

UNION ALL

SELECT
    'SELL_STOCK_RESERVATION' AS check_type,
    l.lot_id AS entity_id,
    CONCAT(t.name, ' / ', v.name) AS entity_name,
    COALESCE(SUM(o.remaining_kg), 0) AS expected_reserved,
    l.reserved_kg AS actual_reserved,
    l.reserved_kg - COALESCE(SUM(o.remaining_kg), 0) AS variance
FROM inventory_lot l
JOIN trader t ON t.trader_id = l.owner_id
JOIN potato_variety v ON v.variety_id = l.variety_id
LEFT JOIN market_order o
  ON o.lot_id = l.lot_id
 AND o.side = 'SELL'
 AND o.status IN ('OPEN', 'PARTIALLY_FILLED')
GROUP BY l.lot_id, t.name, v.name, l.reserved_kg
HAVING variance <> 0;

-- ===========================================================================
-- Q9. EXPLAIN analysis helper for the hot matching-engine query
--     Compare execution plan before and after sql/orders/04_order_indexes.sql.
-- ===========================================================================
EXPLAIN
SELECT order_id, trader_id, limit_price, remaining_kg, placed_at
FROM market_order
WHERE variety_id = 1
  AND side = 'SELL'
  AND status IN ('OPEN', 'PARTIALLY_FILLED')
  AND remaining_kg > 0
  AND trader_id <> 6
  AND limit_price <= 80.00
ORDER BY limit_price ASC, placed_at ASC, order_id ASC;

-- ===========================================================================
-- Q10. Cumulative order book depth (running sum per price level)
-- ===========================================================================
SELECT
    variety_id,
    variety_name,
    side,
    limit_price,
    order_count,
    total_remaining_kg,
    SUM(total_remaining_kg) OVER (
        PARTITION BY variety_id, side
        ORDER BY
            CASE WHEN side = 'BUY' THEN -limit_price ELSE limit_price END ASC
        ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    ) AS cumulative_kg
FROM v_order_book_depth
ORDER BY
    variety_id,
    side,
    CASE WHEN side = 'BUY' THEN -limit_price ELSE limit_price END ASC;
