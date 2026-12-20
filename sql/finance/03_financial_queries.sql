-- IPE finance: queries
-- Owner: Jyotish Kumar

-- Q1. Every trader's wallet, richest first
SELECT * FROM wallet_summary
ORDER BY money_now DESC;

-- Q2. All ledger entries for one trader (here trader 1), newest first
SELECT l.recorded_at, l.trade_id, l.entry_type, l.amount
FROM ledger_entry l
JOIN wallet w ON w.wallet_id = l.wallet_id
WHERE w.trader_id = 1
ORDER BY l.recorded_at DESC;

-- Q3. How much each trader earned (credits) and spent (debits)
SELECT t.name,
       SUM(CASE WHEN l.entry_type = 'CREDIT' THEN l.amount ELSE 0 END) AS earned,
       SUM(CASE WHEN l.entry_type = 'DEBIT'  THEN l.amount ELSE 0 END) AS spent
FROM trader t
JOIN wallet w       ON w.trader_id = t.trader_id
JOIN ledger_entry l ON l.wallet_id = w.wallet_id
GROUP BY t.trader_id, t.name;

-- Q4. Total kg traded, total value and average price per variety
SELECT v.name AS variety,
       SUM(t.quantity_kg)                     AS total_kg,
       SUM(t.quantity_kg * t.execution_price) AS total_value,
       AVG(t.execution_price)                 AS average_price
FROM trade t
JOIN market_order o   ON o.order_id = t.buy_order_id
JOIN potato_variety v ON v.variety_id = o.variety_id
GROUP BY v.variety_id, v.name;

-- Q5. Traders who have spent more than Rs 20,000 (GROUP BY + HAVING)
SELECT t.name, SUM(l.amount) AS total_spent
FROM trader t
JOIN wallet w       ON w.trader_id = t.trader_id
JOIN ledger_entry l ON l.wallet_id = w.wallet_id
WHERE l.entry_type = 'DEBIT'
GROUP BY t.trader_id, t.name
HAVING SUM(l.amount) > 20000;

-- Q6. Check: any trade whose debit and credit don't match? (should return nothing)
SELECT d.trade_id, d.amount AS debit, c.amount AS credit
FROM ledger_entry d
JOIN ledger_entry c ON c.trade_id = d.trade_id AND c.entry_type = 'CREDIT'
WHERE d.entry_type = 'DEBIT'
  AND d.amount <> c.amount;

-- Q7. Check: any wallet that doesn't match its ledger? (should return nothing)
SELECT * FROM wallet_summary
WHERE money_now <> money_by_ledger;

-- Index check: does MySQL use idx_ledger_wallet for Q2? (look at the "key" column)
EXPLAIN
SELECT * FROM ledger_entry WHERE wallet_id = 1;
