-- =====================================================================
-- IPE finance module: financial queries (FR-10 reporting)
-- Owner: Jyotish Kumar
-- Each query is self-contained; parameters are session variables so the
-- file can be run as-is from the mysql client after seed data is loaded.
-- =====================================================================

SET @wallet_id  = 1;          -- wallet for the statement query (Q2)
SET @variety_id = 1;          -- variety for price history (Q5)
SET @from_date  = '2026-01-01';
SET @to_date    = '2027-01-01';

-- ---------------------------------------------------------------------
-- Q1. Wallet overview: balances, ledger totals and reconciliation status
-- ---------------------------------------------------------------------
SELECT trader_name, role, opening_balance, available_balance,
       reserved_balance, total_balance, total_credits, total_debits,
       is_reconciled
  FROM v_wallet_summary
 ORDER BY total_balance DESC;

-- ---------------------------------------------------------------------
-- Q2. Wallet statement with running balance (window function)
--     Starts from the opening allocation and applies each posting in
--     time order.
-- ---------------------------------------------------------------------
SELECT le.entry_id,
       le.recorded_at,
       le.trade_id,
       le.entry_type,
       le.amount,
       w.opening_balance
         + SUM(CASE le.entry_type WHEN 'CREDIT' THEN le.amount ELSE -le.amount END)
             OVER (ORDER BY le.recorded_at, le.entry_id
                   ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS running_balance
  FROM ledger_entry le
  JOIN wallet w ON w.wallet_id = le.wallet_id
 WHERE le.wallet_id = @wallet_id
 ORDER BY le.recorded_at, le.entry_id;

-- ---------------------------------------------------------------------
-- Q3. Net cash flow per trader in a period, ranked
--     (sellers earn credits, buyers spend debits)
-- ---------------------------------------------------------------------
SELECT t.trader_id,
       t.name,
       t.role,
       SUM(CASE WHEN le.entry_type = 'CREDIT' THEN le.amount ELSE 0 END) AS earned,
       SUM(CASE WHEN le.entry_type = 'DEBIT'  THEN le.amount ELSE 0 END) AS spent,
       SUM(CASE le.entry_type WHEN 'CREDIT' THEN le.amount ELSE -le.amount END) AS net_flow,
       RANK() OVER (ORDER BY SUM(CASE le.entry_type WHEN 'CREDIT' THEN le.amount
                                                     ELSE -le.amount END) DESC) AS net_rank
  FROM ledger_entry le
  JOIN wallet w ON w.wallet_id = le.wallet_id
  JOIN trader t ON t.trader_id = w.trader_id
 WHERE le.recorded_at >= @from_date AND le.recorded_at < @to_date
 GROUP BY t.trader_id, t.name, t.role
 ORDER BY net_rank;

-- ---------------------------------------------------------------------
-- Q4. Daily turnover and volume-weighted average price (VWAP) per variety
-- ---------------------------------------------------------------------
SELECT DATE(tr.executed_at)                                         AS trade_date,
       pv.name                                                      AS variety,
       COUNT(*)                                                     AS trades,
       SUM(tr.quantity_kg)                                          AS volume_kg,
       SUM(ROUND(tr.quantity_kg * tr.execution_price, 2))           AS turnover_pkr,
       ROUND(SUM(tr.quantity_kg * tr.execution_price) / SUM(tr.quantity_kg), 2) AS vwap_per_kg,
       MIN(tr.execution_price)                                      AS low,
       MAX(tr.execution_price)                                      AS high
  FROM trade tr
  JOIN market_order bo ON bo.order_id = tr.buy_order_id
  JOIN potato_variety pv ON pv.variety_id = bo.variety_id
 WHERE tr.executed_at >= @from_date AND tr.executed_at < @to_date
 GROUP BY DATE(tr.executed_at), pv.variety_id, pv.name
 ORDER BY trade_date, variety;

-- ---------------------------------------------------------------------
-- Q5. Trade-to-trade price change for one variety (Great Spud Crash):
--     percentage move of each trade versus the previous trade.
-- ---------------------------------------------------------------------
SELECT tr.trade_id,
       tr.executed_at,
       tr.execution_price,
       LAG(tr.execution_price) OVER w                                AS previous_price,
       ROUND(100 * (tr.execution_price - LAG(tr.execution_price) OVER w)
                 / LAG(tr.execution_price) OVER w, 2)                AS pct_change
  FROM trade tr
  JOIN market_order bo ON bo.order_id = tr.buy_order_id
 WHERE bo.variety_id = @variety_id
WINDOW w AS (ORDER BY tr.executed_at, tr.trade_id)
 ORDER BY tr.executed_at, tr.trade_id;

-- ---------------------------------------------------------------------
-- Q6. Capital tied up: how much of each trader's money is locked in open
--     buy orders, as a share of their total balance.
-- ---------------------------------------------------------------------
SELECT t.name,
       w.reserved_balance,
       w.available_balance + w.reserved_balance AS total_balance,
       ROUND(100 * w.reserved_balance
             / NULLIF(w.available_balance + w.reserved_balance, 0), 1) AS pct_reserved,
       (SELECT COUNT(*) FROM market_order o
         WHERE o.trader_id = t.trader_id AND o.side = 'BUY'
           AND o.status IN ('OPEN','PARTIALLY_FILLED'))           AS open_buy_orders
  FROM wallet w
  JOIN trader t ON t.trader_id = w.trader_id
 WHERE w.reserved_balance > 0
 ORDER BY pct_reserved DESC;

-- ---------------------------------------------------------------------
-- Q7. Largest counterparties: total value traded between each
--     buyer/seller pair.
-- ---------------------------------------------------------------------
SELECT b.name AS buyer,
       s.name AS seller,
       COUNT(*)                                              AS trades,
       SUM(tr.quantity_kg)                                   AS kg,
       SUM(ROUND(tr.quantity_kg * tr.execution_price, 2))    AS value_pkr
  FROM trade tr
  JOIN market_order bo ON bo.order_id = tr.buy_order_id
  JOIN market_order so ON so.order_id = tr.sell_order_id
  JOIN trader b ON b.trader_id = bo.trader_id
  JOIN trader s ON s.trader_id = so.trader_id
 GROUP BY b.trader_id, b.name, s.trader_id, s.name
 ORDER BY value_pkr DESC
 LIMIT 10;

-- ---------------------------------------------------------------------
-- Q8. Integrity audit: every row returned is a problem.
--     (unreconciled wallets, reservation gaps, unbalanced trades)
-- ---------------------------------------------------------------------
SELECT 'wallet not reconciled' AS problem, wallet_id AS ref_id,
       total_balance - ledger_balance AS difference
  FROM v_wallet_summary WHERE is_reconciled = 0
UNION ALL
SELECT 'reservation gap', wallet_id, reservation_gap
  FROM v_reservation_check WHERE reservation_gap <> 0
UNION ALL
SELECT 'trade ledger unbalanced', trade_id,
       COALESCE(debit_amount, 0) - COALESCE(credit_amount, 0)
  FROM v_trade_settlement WHERE NOT is_balanced
UNION ALL
SELECT 'market total drifted', NULL,
       (SELECT SUM(available_balance + reserved_balance) FROM wallet)
     - (SELECT SUM(opening_balance) FROM wallet)
  FROM DUAL
 WHERE (SELECT SUM(available_balance + reserved_balance) FROM wallet)
    <> (SELECT SUM(opening_balance) FROM wallet);

-- ---------------------------------------------------------------------
-- Index check: EXPLAIN for the two hot paths (see sql/finance/README.md)
-- ---------------------------------------------------------------------
EXPLAIN
SELECT le.entry_id, le.amount
  FROM ledger_entry le
 WHERE le.wallet_id = @wallet_id
 ORDER BY le.recorded_at;

EXPLAIN
SELECT order_id, limit_price, remaining_kg
  FROM market_order
 WHERE variety_id = @variety_id AND side = 'SELL' AND status IN ('OPEN','PARTIALLY_FILLED')
 ORDER BY limit_price, placed_at;
