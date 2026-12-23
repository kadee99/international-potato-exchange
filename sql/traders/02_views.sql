-- IPE traders: views
-- Owner: Bilal Ghazi
-- Stock, orders and trades are each totalled in their own subquery. Joining
-- them directly would repeat rows and inflate the sums.

-- One row per trader: money, stock and open orders
CREATE OR REPLACE VIEW trader_directory AS
SELECT t.trader_id, t.name, t.contact, t.role,
       w.available_balance, w.reserved_balance,
       IFNULL(s.stock_kg, 0)    AS stock_kg,
       IFNULL(o.open_orders, 0) AS open_orders
FROM trader t
LEFT JOIN wallet w ON w.trader_id = t.trader_id
LEFT JOIN (SELECT owner_id, SUM(available_kg + reserved_kg) AS stock_kg
           FROM inventory_lot GROUP BY owner_id) s ON s.owner_id = t.trader_id
LEFT JOIN (SELECT trader_id, COUNT(*) AS open_orders
           FROM market_order WHERE status IN ('OPEN', 'PARTIALLY_FILLED')
           GROUP BY trader_id) o ON o.trader_id = t.trader_id;

-- Every trade with names instead of IDs
CREATE OR REPLACE VIEW trade_history AS
SELECT x.trade_id, x.executed_at, v.name AS variety,
       b.trader_id AS buyer_id,  bt.name AS buyer,
       s.trader_id AS seller_id, st.name AS seller,
       x.quantity_kg, x.execution_price,
       x.quantity_kg * x.execution_price AS trade_value
FROM trade x
JOIN market_order b   ON b.order_id = x.buy_order_id
JOIN market_order s   ON s.order_id = x.sell_order_id
JOIN trader bt        ON bt.trader_id = b.trader_id
JOIN trader st        ON st.trader_id = s.trader_id
JOIN potato_variety v ON v.variety_id = b.variety_id;

-- Kg bought and sold per trader, including traders who have never traded
CREATE OR REPLACE VIEW trader_activity AS
SELECT t.trader_id, t.name, t.role,
       IFNULL(b.kg, 0) AS bought_kg, IFNULL(b.value, 0) AS bought_value,
       IFNULL(s.kg, 0) AS sold_kg,   IFNULL(s.value, 0) AS sold_value
FROM trader t
LEFT JOIN (SELECT buyer_id, SUM(quantity_kg) AS kg, SUM(trade_value) AS value
           FROM trade_history GROUP BY buyer_id) b ON b.buyer_id = t.trader_id
LEFT JOIN (SELECT seller_id, SUM(quantity_kg) AS kg, SUM(trade_value) AS value
           FROM trade_history GROUP BY seller_id) s ON s.seller_id = t.trader_id;
