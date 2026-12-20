-- Only for the untouched fixture. Leave no committed changes.
START TRANSACTION;
-- Two orders per account and lot, each individually covered, together short.
INSERT INTO market_order(trader_id,variety_id,lot_id,side,limit_price,original_kg,remaining_kg)
    VALUES (2,1,1,'SELL',6,10,10), (1,1,NULL,'BUY',8,10,10);
-- A cancelled order must not absorb extra reservations.
INSERT INTO market_order(trader_id,variety_id,side,status,limit_price,original_kg,remaining_kg)
    VALUES (1,1,'BUY','CANCELLED',8,20,20);
-- A recorded trade without order updates. The debit has the wrong amount
-- and the credit went to the wrong wallet.
INSERT INTO trade(buy_order_id,sell_order_id,execution_price,quantity_kg)
    VALUES (2,1,7.25,4);
INSERT INTO ledger_entry(wallet_id,trade_id,entry_type,amount)
    VALUES (1,1,'DEBIT',30), (1,1,'CREDIT',29);
SELECT fault, entity_id, CAST(expected AS DECIMAL(12,2)), CAST(actual AS DECIMAL(12,2))
FROM settlement_exceptions ORDER BY fault, entity_id;
ROLLBACK;
