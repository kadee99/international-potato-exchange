-- =====================================================================
-- IPE finance module: reporting views
-- Owner: Jyotish Kumar
-- Load after 01_wallet_ledger.sql
-- =====================================================================

-- Wallet balances with ledger totals and a reconciliation flag.
-- is_reconciled = 1 when available + reserved = opening + credits - debits
CREATE OR REPLACE VIEW v_wallet_summary AS
SELECT w.wallet_id,
       t.trader_id,
       t.name                                         AS trader_name,
       t.role,
       w.opening_balance,
       w.available_balance,
       w.reserved_balance,
       w.available_balance + w.reserved_balance       AS total_balance,
       COALESCE(l.total_credits, 0)                   AS total_credits,
       COALESCE(l.total_debits, 0)                    AS total_debits,
       w.opening_balance + COALESCE(l.total_credits, 0)
                         - COALESCE(l.total_debits, 0) AS ledger_balance,
       (w.available_balance + w.reserved_balance)
         = (w.opening_balance + COALESCE(l.total_credits, 0)
                              - COALESCE(l.total_debits, 0)) AS is_reconciled
  FROM wallet w
  JOIN trader t ON t.trader_id = w.trader_id
  LEFT JOIN (
        SELECT wallet_id,
               SUM(CASE WHEN entry_type = 'CREDIT' THEN amount ELSE 0 END) AS total_credits,
               SUM(CASE WHEN entry_type = 'DEBIT'  THEN amount ELSE 0 END) AS total_debits
          FROM ledger_entry
         GROUP BY wallet_id) l ON l.wallet_id = w.wallet_id;

-- Reserved funds vs what open BUY orders say should be reserved.
-- reservation_gap must be 0 for every wallet.
CREATE OR REPLACE VIEW v_reservation_check AS
SELECT w.wallet_id,
       w.trader_id,
       w.reserved_balance,
       COALESCE(o.expected_reserved, 0)                     AS expected_reserved,
       w.reserved_balance - COALESCE(o.expected_reserved, 0) AS reservation_gap
  FROM wallet w
  LEFT JOIN (
        SELECT trader_id,
               SUM(ROUND(remaining_kg * limit_price, 2)) AS expected_reserved
          FROM market_order
         WHERE side = 'BUY'
           AND status IN ('OPEN','PARTIALLY_FILLED')
         GROUP BY trader_id) o ON o.trader_id = w.trader_id;

-- One row per trade with both ledger legs side by side.
-- A healthy trade has is_balanced = 1.
CREATE OR REPLACE VIEW v_trade_settlement AS
SELECT tr.trade_id,
       tr.executed_at,
       bo.trader_id                                    AS buyer_id,
       so.trader_id                                    AS seller_id,
       bo.variety_id,
       tr.quantity_kg,
       tr.execution_price,
       ROUND(tr.quantity_kg * tr.execution_price, 2)  AS trade_value,
       d.amount                                        AS debit_amount,
       c.amount                                        AS credit_amount,
       (d.amount IS NOT NULL AND c.amount IS NOT NULL
        AND d.amount = c.amount
        AND d.amount = ROUND(tr.quantity_kg * tr.execution_price, 2)
        AND dw.trader_id = bo.trader_id
        AND cw.trader_id = so.trader_id)               AS is_balanced
  FROM trade tr
  JOIN market_order bo ON bo.order_id = tr.buy_order_id
  JOIN market_order so ON so.order_id = tr.sell_order_id
  LEFT JOIN ledger_entry d  ON d.trade_id = tr.trade_id AND d.entry_type = 'DEBIT'
  LEFT JOIN wallet       dw ON dw.wallet_id = d.wallet_id
  LEFT JOIN ledger_entry c  ON c.trade_id = tr.trade_id AND c.entry_type = 'CREDIT'
  LEFT JOIN wallet       cw ON cw.wallet_id = c.wallet_id;
