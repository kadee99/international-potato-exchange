-- Read-only exception report. A reconciled market returns no rows.
-- Aggregate each side separately so multiple fills do not multiply reservations.
CREATE OR REPLACE VIEW settlement_exceptions AS
WITH open_buys AS (
    SELECT trader_id, SUM(remaining_kg * limit_price) AS due
    FROM market_order
    WHERE side = 'BUY' AND status IN ('OPEN','PARTIALLY_FILLED')
    GROUP BY trader_id
), open_sales AS (
    SELECT lot_id, SUM(remaining_kg) AS due
    FROM market_order
    WHERE side = 'SELL' AND status IN ('OPEN','PARTIALLY_FILLED')
    GROUP BY lot_id
), fills AS (
    SELECT buy_order_id AS order_id, quantity_kg FROM trade
    UNION ALL
    SELECT sell_order_id, quantity_kg FROM trade
), totals AS (
    SELECT order_id, SUM(quantity_kg) AS kg FROM fills GROUP BY order_id
)
SELECT 'BUY_RESERVE_USD' AS fault, t.trader_id AS entity_id,
       COALESCE(b.due,0) AS expected, w.reserved_balance AS actual
FROM trader t
LEFT JOIN wallet w ON w.trader_id = t.trader_id
LEFT JOIN open_buys b ON b.trader_id = t.trader_id
WHERE w.reserved_balance <> COALESCE(b.due,0) OR (b.due > 0 AND w.wallet_id IS NULL)
UNION ALL
SELECT 'SELL_RESERVE_KG', l.lot_id, COALESCE(s.due,0), l.reserved_kg
FROM inventory_lot l LEFT JOIN open_sales s ON s.lot_id = l.lot_id
WHERE l.reserved_kg <> COALESCE(s.due,0)
UNION ALL
SELECT 'ORDER_FILL_KG', o.order_id, COALESCE(f.kg,0), o.original_kg - o.remaining_kg
FROM market_order o LEFT JOIN totals f ON f.order_id = o.order_id
WHERE o.original_kg - o.remaining_kg <> COALESCE(f.kg,0)
UNION ALL
-- Look up each required leg by trader as well as type. A missing or
-- misdirected leg appears as NULL even if the two amounts happen to match.
SELECT CONCAT('TRADE_',leg.kind,'_USD'), x.trade_id,
       x.execution_price * x.quantity_kg, e.amount
FROM trade x
CROSS JOIN (SELECT 'DEBIT' AS kind UNION ALL SELECT 'CREDIT') leg
JOIN market_order o ON o.order_id = IF(leg.kind='DEBIT', x.buy_order_id, x.sell_order_id)
LEFT JOIN wallet w ON w.trader_id = o.trader_id
LEFT JOIN ledger_entry e ON e.trade_id = x.trade_id AND e.entry_type = leg.kind
                         AND e.wallet_id = w.wallet_id
WHERE e.entry_id IS NULL OR e.amount <> x.execution_price * x.quantity_kg;
