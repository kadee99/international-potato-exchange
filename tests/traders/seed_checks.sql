-- Integrity checks for the sample data. Every row returned is a problem.
-- Owner: Bilal Ghazi
SELECT 'wallet does not match ledger' AS problem, w.trader_id AS id
FROM wallet w
LEFT JOIN (SELECT wallet_id, SUM(IF(entry_type = 'CREDIT', amount, -amount)) AS net
           FROM ledger_entry GROUP BY wallet_id) l ON l.wallet_id = w.wallet_id
WHERE w.available_balance + w.reserved_balance <> w.opening_balance + IFNULL(l.net, 0)
UNION ALL
SELECT 'reserved money does not match open buy orders', w.trader_id
FROM wallet w
WHERE w.reserved_balance <> (SELECT IFNULL(SUM(remaining_kg * limit_price), 0) FROM market_order o
    WHERE o.trader_id = w.trader_id AND o.side = 'BUY' AND o.status IN ('OPEN', 'PARTIALLY_FILLED'))
UNION ALL
SELECT 'reserved stock does not match open sell orders', l.lot_id
FROM inventory_lot l
WHERE l.reserved_kg <> (SELECT IFNULL(SUM(remaining_kg), 0) FROM market_order o
    WHERE o.lot_id = l.lot_id AND o.status IN ('OPEN', 'PARTIALLY_FILLED'))
UNION ALL
SELECT 'filled kg does not match trades', o.order_id
FROM market_order o
WHERE o.original_kg - o.remaining_kg <> (SELECT IFNULL(SUM(quantity_kg), 0) FROM trade t
    WHERE o.order_id IN (t.buy_order_id, t.sell_order_id))
UNION ALL
SELECT 'status does not match remaining kg', order_id
FROM market_order
WHERE (status = 'OPEN' AND remaining_kg <> original_kg)
   OR (status = 'PARTIALLY_FILLED' AND (remaining_kg = 0 OR remaining_kg = original_kg))
   OR (status = 'FILLED' AND remaining_kg <> 0)
   OR (status = 'CANCELLED' AND remaining_kg = 0)
UNION ALL
SELECT 'sell order uses a lot of another owner or variety', o.order_id
FROM market_order o JOIN inventory_lot l ON l.lot_id = o.lot_id
WHERE l.owner_id <> o.trader_id OR l.variety_id <> o.variety_id
UNION ALL
SELECT 'trade breaks the matching rules', t.trade_id
FROM trade t
JOIN market_order b ON b.order_id = t.buy_order_id
JOIN market_order s ON s.order_id = t.sell_order_id
WHERE b.side <> 'BUY' OR s.side <> 'SELL' OR b.variety_id <> s.variety_id
   OR b.trader_id = s.trader_id
   OR t.execution_price NOT BETWEEN s.limit_price AND b.limit_price
   OR t.executed_at < GREATEST(b.placed_at, s.placed_at)
UNION ALL
SELECT 'trade does not have exactly one debit and one credit', t.trade_id
FROM trade t LEFT JOIN ledger_entry l ON l.trade_id = t.trade_id
    AND l.amount = t.quantity_kg * t.execution_price
GROUP BY t.trade_id
HAVING COUNT(DISTINCT l.entry_type) <> 2
UNION ALL
SELECT 'buyer does not hold the stock they bought', b.trader_id
FROM trade t
JOIN market_order b ON b.order_id = t.buy_order_id
JOIN market_order s ON s.order_id = t.sell_order_id
JOIN inventory_lot l ON l.lot_id = s.lot_id
GROUP BY b.trader_id, b.variety_id, l.warehouse_id
HAVING SUM(t.quantity_kg) <> (SELECT IFNULL(SUM(x.available_kg + x.reserved_kg), 0)
    FROM inventory_lot x WHERE x.owner_id = b.trader_id
      AND x.variety_id = b.variety_id AND x.warehouse_id = l.warehouse_id)
UNION ALL
SELECT 'warehouse over capacity', h.warehouse_id
FROM warehouse h JOIN inventory_lot l ON l.warehouse_id = h.warehouse_id
GROUP BY h.warehouse_id, h.capacity_kg
HAVING SUM(l.available_kg + l.reserved_kg) > h.capacity_kg
UNION ALL
SELECT 'shipped more than was traded', t.trade_id
FROM trade t JOIN shipment s ON s.trade_id = t.trade_id
GROUP BY t.trade_id, t.quantity_kg
HAVING SUM(s.quantity_kg) > t.quantity_kg
UNION ALL
SELECT 'shipment status does not match its events', s.shipment_id
FROM shipment s LEFT JOIN shipment_event e ON e.shipment_id = s.shipment_id
GROUP BY s.shipment_id, s.status
HAVING s.status <> CASE WHEN SUM(e.event_type = 'DELIVERED') > 0 THEN 'DELIVERED'
                        WHEN COUNT(e.event_id) > 0 THEN 'DISPATCHED' ELSE 'PENDING' END
UNION ALL
SELECT 'shipment event is before the trade', e.event_id
FROM shipment_event e
JOIN shipment s ON s.shipment_id = e.shipment_id
JOIN trade t    ON t.trade_id = s.trade_id
WHERE e.occurred_at < t.executed_at;
