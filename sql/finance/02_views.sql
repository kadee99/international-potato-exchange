-- IPE finance: wallet summary view
-- Shows each trader's money and checks it against the ledger.
-- money_now should always equal opening + credits - debits.

CREATE OR REPLACE VIEW wallet_summary AS
SELECT t.name,
       w.opening_balance,
       w.available_balance,
       w.reserved_balance,
       w.available_balance + w.reserved_balance AS money_now,
       w.opening_balance
         + (SELECT IFNULL(SUM(amount), 0) FROM ledger_entry
             WHERE wallet_id = w.wallet_id AND entry_type = 'CREDIT')
         - (SELECT IFNULL(SUM(amount), 0) FROM ledger_entry
             WHERE wallet_id = w.wallet_id AND entry_type = 'DEBIT') AS money_by_ledger
FROM wallet w
JOIN trader t ON t.trader_id = w.trader_id;
