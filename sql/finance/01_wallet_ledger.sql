-- IPE finance: wallets and ledger
-- Owner: Jyotish Kumar
-- Run after sql/schema/01_schema.sql
--
-- These procedures do NOT commit. Whoever calls them starts the
-- transaction and does COMMIT (or ROLLBACK if something fails).

DROP PROCEDURE IF EXISTS register_trader;
DROP PROCEDURE IF EXISTS reserve_funds;
DROP PROCEDURE IF EXISTS release_funds;
DROP PROCEDURE IF EXISTS settle_trade_money;
DROP TRIGGER IF EXISTS ledger_no_update;
DROP TRIGGER IF EXISTS ledger_no_delete;

DELIMITER //

-- 1. Create a trader and their wallet together
CREATE PROCEDURE register_trader(
    IN p_name VARCHAR(100),
    IN p_contact VARCHAR(100),
    IN p_role VARCHAR(20),
    IN p_starting_money DECIMAL(12,2))
BEGIN
    IF p_starting_money IS NULL OR p_starting_money < 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Starting money cannot be negative';
    END IF;

    INSERT INTO trader (name, contact, role)
    VALUES (p_name, p_contact, p_role);

    INSERT INTO wallet (trader_id, opening_balance, available_balance, reserved_balance)
    VALUES (LAST_INSERT_ID(), p_starting_money, p_starting_money, 0);
END //

-- 2. When a BUY order is placed, lock away (reserve) the money for it
CREATE PROCEDURE reserve_funds(IN p_trader_id INT, IN p_amount DECIMAL(12,2))
BEGIN
    DECLARE v_available DECIMAL(12,2);

    IF p_amount IS NULL OR p_amount <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Amount must be more than zero';
    END IF;

    -- FOR UPDATE locks this wallet row until the transaction ends,
    -- so two orders can't spend the same money at the same time
    SELECT available_balance INTO v_available
    FROM wallet WHERE trader_id = p_trader_id
    FOR UPDATE;

    IF v_available IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Trader has no wallet';
    END IF;

    IF v_available < p_amount THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Not enough money in wallet';
    END IF;

    UPDATE wallet
    SET available_balance = available_balance - p_amount,
        reserved_balance  = reserved_balance  + p_amount
    WHERE trader_id = p_trader_id;
END //

-- 3. When a BUY order is cancelled, give the reserved money back
CREATE PROCEDURE release_funds(IN p_trader_id INT, IN p_amount DECIMAL(12,2))
BEGIN
    DECLARE v_reserved DECIMAL(12,2);

    IF p_amount IS NULL OR p_amount <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Amount must be more than zero';
    END IF;

    SELECT reserved_balance INTO v_reserved
    FROM wallet WHERE trader_id = p_trader_id
    FOR UPDATE;

    IF v_reserved IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Trader has no wallet';
    END IF;

    IF v_reserved < p_amount THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Cannot release more than is reserved';
    END IF;

    UPDATE wallet
    SET reserved_balance  = reserved_balance  - p_amount,
        available_balance = available_balance + p_amount
    WHERE trader_id = p_trader_id;
END //

-- 4. Move the money for one trade from buyer to seller.
--    Kareem's settlement calls this inside his transaction.
--
--    Example: buyer bid Rs 85/kg, trade happens at Rs 80/kg for 200 kg.
--      buyer had reserved 200 x 85 = 17,000
--      buyer pays         200 x 80 = 16,000
--      buyer gets back    17,000 - 16,000 = 1,000
--      seller receives    16,000
CREATE PROCEDURE settle_trade_money(IN p_trade_id INT)
BEGIN
    DECLARE v_qty INT;
    DECLARE v_price DECIMAL(10,2);
    DECLARE v_buy_limit DECIMAL(10,2);
    DECLARE v_buyer_wallet INT;
    DECLARE v_seller_wallet INT;
    DECLARE v_amount DECIMAL(12,2);
    DECLARE v_was_reserved DECIMAL(12,2);
    DECLARE v_buyer_reserved DECIMAL(12,2);

    -- find the trade, the buyer's limit price, and both wallets
    SELECT t.quantity_kg, t.execution_price, b.limit_price, bw.wallet_id, sw.wallet_id
    INTO v_qty, v_price, v_buy_limit, v_buyer_wallet, v_seller_wallet
    FROM trade t
    JOIN market_order b ON b.order_id = t.buy_order_id
    JOIN market_order s ON s.order_id = t.sell_order_id
    JOIN wallet bw ON bw.trader_id = b.trader_id
    JOIN wallet sw ON sw.trader_id = s.trader_id
    WHERE t.trade_id = p_trade_id;

    -- if the SELECT found nothing, the variables are still NULL
    IF v_qty IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Trade not found, or buyer or seller has no wallet';
    END IF;

    IF EXISTS (SELECT 1 FROM ledger_entry WHERE trade_id = p_trade_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Trade money already settled';
    END IF;

    SET v_amount       = v_qty * v_price;      -- what the buyer pays
    SET v_was_reserved = v_qty * v_buy_limit;  -- what was locked for these kg

    -- lock the buyer's wallet and check the reserved money is there
    SELECT reserved_balance INTO v_buyer_reserved
    FROM wallet WHERE wallet_id = v_buyer_wallet
    FOR UPDATE;

    IF v_buyer_reserved < v_was_reserved THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Buyer does not have enough reserved money';
    END IF;

    -- buyer: remove the reservation, refund the difference
    UPDATE wallet
    SET reserved_balance  = reserved_balance  - v_was_reserved,
        available_balance = available_balance + (v_was_reserved - v_amount)
    WHERE wallet_id = v_buyer_wallet;

    -- seller: receive the money
    UPDATE wallet
    SET available_balance = available_balance + v_amount
    WHERE wallet_id = v_seller_wallet;

    -- record both sides in the ledger
    INSERT INTO ledger_entry (wallet_id, trade_id, entry_type, amount) VALUES
        (v_buyer_wallet,  p_trade_id, 'DEBIT',  v_amount),
        (v_seller_wallet, p_trade_id, 'CREDIT', v_amount);
END //

-- Triggers: the ledger is a permanent record, so nobody may edit or delete it
CREATE TRIGGER ledger_no_update
BEFORE UPDATE ON ledger_entry
FOR EACH ROW
BEGIN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ledger entries cannot be changed';
END //

CREATE TRIGGER ledger_no_delete
BEFORE DELETE ON ledger_entry
FOR EACH ROW
BEGIN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ledger entries cannot be deleted';
END //

DELIMITER ;
