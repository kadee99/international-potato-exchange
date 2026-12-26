-- MySQL 8, InnoDB. Call on an idle connection. See CONTRACT.md for dependencies.
DROP PROCEDURE IF EXISTS settle_trade;
DELIMITER $$
CREATE PROCEDURE settle_trade(
    IN p_buy_id INT, IN p_sell_id INT,
    IN p_kg DECIMAL(30,12), IN p_price DECIMAL(30,12),
    OUT p_trade_id INT
)
BEGIN
    SET p_trade_id = NULL;
    IF p_buy_id IS NULL OR p_sell_id IS NULL OR p_buy_id = p_sell_id
       OR p_kg IS NULL OR p_kg <= 0 OR p_kg <> FLOOR(p_kg)
       OR p_price IS NULL OR p_price <= 0 OR p_price <> ROUND(p_price, 2) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Expected distinct orders, whole kg and positive USD to cents';
    END IF;

    -- Also rejects an active caller transaction before START could implicitly commit it.
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    BEGIN
        DECLARE v_lock, v_buyer, v_seller, v_variety, v_lot, v_trade, v_buyer_lot INT;
        DECLARE v_buy_left, v_sell_left INT;
        DECLARE v_limit DECIMAL(10,2);
        DECLARE EXIT HANDLER FOR SQLEXCEPTION
        BEGIN
            ROLLBACK;
            RESIGNAL;
        END;
        DECLARE EXIT HANDLER FOR NOT FOUND
        BEGIN
            ROLLBACK;
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Missing or ineligible order, wallet or reserved stock';
        END;

        START TRANSACTION;
        -- Separate point reads give a stable acquisition order regardless of query plan.
        SELECT order_id INTO v_lock FROM market_order
            WHERE order_id = LEAST(p_buy_id, p_sell_id) FOR UPDATE;
        SELECT order_id INTO v_lock FROM market_order
            WHERE order_id = GREATEST(p_buy_id, p_sell_id) FOR UPDATE;
        SELECT trader_id, variety_id, remaining_kg, limit_price
            INTO v_buyer, v_variety, v_buy_left, v_limit
            FROM market_order WHERE order_id = p_buy_id AND side = 'BUY'
            AND status IN ('OPEN','PARTIALLY_FILLED') AND limit_price >= p_price;
        SELECT trader_id, lot_id, remaining_kg INTO v_seller, v_lot, v_sell_left
            FROM market_order WHERE order_id = p_sell_id AND side = 'SELL'
            AND status IN ('OPEN','PARTIALLY_FILLED') AND limit_price <= p_price
            AND variety_id = v_variety;
        IF v_buyer = v_seller OR p_kg > LEAST(v_buy_left, v_sell_left) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Self-trade or overfill';
        END IF;

        SELECT wallet_id INTO v_lock FROM wallet
            WHERE trader_id = LEAST(v_buyer, v_seller) FOR UPDATE;
        SELECT wallet_id INTO v_lock FROM wallet
            WHERE trader_id = GREATEST(v_buyer, v_seller) FOR UPDATE;
        SELECT wallet_id INTO v_lock FROM wallet
            WHERE trader_id = v_buyer AND reserved_balance >= v_limit * v_buy_left;
        SELECT lot_id INTO v_lock FROM inventory_lot WHERE lot_id = v_lot
            AND owner_id = v_seller AND variety_id = v_variety
            AND reserved_kg >= v_sell_left FOR UPDATE;

        INSERT INTO trade (buy_order_id, sell_order_id, quantity_kg, execution_price)
            VALUES (p_buy_id, p_sell_id, p_kg, p_price);
        SET v_trade = LAST_INSERT_ID();
        CALL apply_order_fill(p_buy_id, p_kg);
        CALL apply_order_fill(p_sell_id, p_kg);
        CALL sp_transfer_ownership(v_lot, v_buyer, p_kg, v_buyer_lot);
        CALL settle_trade_money(v_trade);
        COMMIT;
        SET p_trade_id = v_trade;
    END;
END$$
DELIMITER ;
