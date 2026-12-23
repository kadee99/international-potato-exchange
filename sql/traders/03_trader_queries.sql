-- IPE traders: queries
-- Owner: Bilal Ghazi
-- Run after the views and sql/seed/01_seed.sql

-- Q1. All restaurants, by name
SELECT trader_id, name, contact FROM trader
WHERE role = 'RESTAURANT'
ORDER BY name;

-- Q2. Search traders by part of a name
SELECT trader_id, name, role FROM trader
WHERE name LIKE '%Farm%';

-- Q3. How many traders of each role, and their total money
SELECT t.role, COUNT(*) AS traders,
       SUM(w.available_balance + w.reserved_balance) AS total_money
FROM trader t
JOIN wallet w ON w.trader_id = t.trader_id
GROUP BY t.role;

-- Q4. Traders who have never placed an order
SELECT t.trader_id, t.name, t.role
FROM trader t
WHERE NOT EXISTS (SELECT 1 FROM market_order o WHERE o.trader_id = t.trader_id);

-- Q5. Order book: best bid and best ask per variety
SELECT v.name AS variety,
       MAX(CASE WHEN o.side = 'BUY'  THEN o.limit_price END) AS best_bid,
       MIN(CASE WHEN o.side = 'SELL' THEN o.limit_price END) AS best_ask
FROM potato_variety v
LEFT JOIN market_order o ON o.variety_id = v.variety_id
                        AND o.status IN ('OPEN', 'PARTIALLY_FILLED')
GROUP BY v.variety_id, v.name
ORDER BY v.name;

-- Q6. Rank sellers by sales value (window function)
SELECT RANK() OVER (ORDER BY sold_value DESC) AS place, name, sold_kg, sold_value
FROM trader_activity
WHERE sold_kg > 0
ORDER BY place, name;

-- Q7. Traders who hold more money than the average for their role
SELECT t.name, t.role, w.available_balance + w.reserved_balance AS money
FROM trader t
JOIN wallet w ON w.trader_id = t.trader_id
WHERE w.available_balance + w.reserved_balance >
      (SELECT AVG(w2.available_balance + w2.reserved_balance)
       FROM trader t2 JOIN wallet w2 ON w2.trader_id = t2.trader_id
       WHERE t2.role = t.role)
ORDER BY t.role, money DESC;

-- Q8. Price change between consecutive trades of a variety. Shows the crash.
SELECT variety, executed_at, execution_price,
       ROUND(100 * (execution_price / previous_price - 1), 1) AS change_percent
FROM (SELECT trade_id, variety, executed_at, execution_price,
             LAG(execution_price) OVER (PARTITION BY variety
                                        ORDER BY executed_at, trade_id) AS previous_price
      FROM trade_history) p
WHERE previous_price IS NOT NULL
ORDER BY variety, executed_at, trade_id;

-- Q9. Traders who have placed both buy and sell orders (resellers)
SELECT t.name, t.role
FROM trader t
JOIN market_order o ON o.trader_id = t.trader_id
GROUP BY t.trader_id, t.name, t.role
HAVING COUNT(DISTINCT o.side) = 2;

-- Index check: the UNIQUE key on contact makes this a single-row lookup.
-- Look for type = const and key = contact.
EXPLAIN SELECT * FROM trader WHERE contact = 'orders@spudbistro.example';
