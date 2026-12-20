-- Run after fixture.sql in a fresh, isolated schema. Stop on the first error.
DELIMITER $$
CREATE PROCEDURE expect_rejection(IN kg DECIMAL(20,6), IN price DECIMAL(20,6), IN reason VARCHAR(128))
BEGIN
    DECLARE failure VARCHAR(128);
    DECLARE trade_key INT;
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLSTATE '45000'
            GET DIAGNOSTICS CONDITION 1 failure = MESSAGE_TEXT;
        CALL settle_trade(2,1,kg,price,trade_key);
    END;
    IF failure IS NULL OR failure NOT LIKE reason THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Expected rejection missing or wrong reason';
    END IF;
END$$

CREATE PROCEDURE check_state(IN filled INT, IN paid DECIMAL(12,2), IN trades INT)
BEGIN
    DECLARE expected_status VARCHAR(20);
    SET expected_status = CASE filled WHEN 0 THEN 'OPEN' WHEN 100 THEN 'FILLED' ELSE 'PARTIALLY_FILLED' END;
    IF (SELECT COUNT(*) FROM trade) <> trades
       OR (SELECT COUNT(*) FROM market_order WHERE remaining_kg = 100-filled AND status = expected_status) <> 2
       OR (SELECT COUNT(*) FROM inventory_lot WHERE owner_id = 2 AND reserved_kg = 100-filled AND available_kg = 0) <> 1
       OR (SELECT COALESCE(SUM(available_kg),0) FROM inventory_lot WHERE owner_id = 1 AND warehouse_id = 1 AND variety_id = 1) <> filled
       OR (SELECT SUM(available_kg + reserved_kg) FROM inventory_lot) <> 100
       OR (SELECT COUNT(*) FROM wallet WHERE trader_id = 1 AND available_balance = 200+8*filled-paid AND reserved_balance = 800-8*filled) <> 1
       OR (SELECT COUNT(*) FROM wallet WHERE trader_id = 2 AND available_balance = paid AND reserved_balance = 0) <> 1
       OR (SELECT COUNT(*) FROM ledger_entry) <> 2*trades
       OR (SELECT COUNT(*) FROM trade t
           JOIN ledger_entry d ON d.trade_id=t.trade_id AND d.entry_type='DEBIT' AND d.wallet_id=1
           JOIN ledger_entry c ON c.trade_id=t.trade_id AND c.entry_type='CREDIT' AND c.wallet_id=2
           WHERE d.amount=c.amount AND d.amount=t.quantity_kg*t.execution_price) <> trades THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Settlement reconciliation failed';
    END IF;
END$$
DELIMITER ;

CALL expect_rejection(101,7,'Self-trade or overfill');
CALL expect_rejection(1.5,7,'Expected distinct%');
CALL expect_rejection(1,7.001,'Expected distinct%');
CALL expect_rejection(1,5.99,'Missing or ineligible%');
CALL expect_rejection(1,8.01,'Missing or ineligible%');
UPDATE market_order SET variety_id=2 WHERE order_id=2;
CALL expect_rejection(1,7,'Missing or ineligible%');
UPDATE market_order SET variety_id=1 WHERE order_id=2;
CALL release_funds(1,1);
CALL expect_rejection(1,7,'Missing or ineligible%');
CALL reserve_funds(1,1);
UPDATE inventory_lot SET reserved_kg=99 WHERE lot_id=1;
CALL expect_rejection(1,7,'Missing or ineligible%');
UPDATE inventory_lot SET reserved_kg=100 WHERE lot_id=1;
CALL check_state(0,0,0);

CALL settle_trade(2,1,40,7.25,@first_id);
CALL check_state(40,290,1);
DELIMITER $$
CREATE TRIGGER fail_credit BEFORE INSERT ON ledger_entry FOR EACH ROW
BEGIN
    IF NEW.entry_type = 'CREDIT' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Test credit failure';
    END IF;
END$$
DELIMITER ;
CALL expect_rejection(60,8,'Test credit failure');
CALL check_state(40,290,1);
DROP TRIGGER fail_credit;
CALL settle_trade(2,1,60,8,@last_id);
CALL expect_rejection(1,8,'Missing or ineligible%');
CALL check_state(100,770,2);
SELECT 'Settlement checks passed' AS result, @first_id AS first_trade, @last_id AS final_trade;
