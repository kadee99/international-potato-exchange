-- IPE traders: create, read, update, delete
-- Owner: Bilal Ghazi
-- Run after sql/schema/01_schema.sql and sql/finance/01_wallet_ledger.sql
--
-- These procedures do NOT commit, same as the finance ones. The caller does
-- START TRANSACTION, calls them, then COMMIT (or ROLLBACK on an error).

DROP PROCEDURE IF EXISTS create_trader;
DROP PROCEDURE IF EXISTS get_trader;
DROP PROCEDURE IF EXISTS update_trader;
DROP PROCEDURE IF EXISTS delete_trader;
DROP PROCEDURE IF EXISTS check_trader_details;

DELIMITER //

-- Shared validation for create and update
CREATE PROCEDURE check_trader_details(
    IN p_name VARCHAR(100), IN p_contact VARCHAR(100), IN p_role VARCHAR(20))
BEGIN
    IF p_name IS NULL OR TRIM(p_name) = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Trader name is required';
    END IF;
    IF p_contact IS NULL OR TRIM(p_contact) = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Trader contact is required';
    END IF;
    IF p_role IS NULL OR p_role NOT IN ('FARMER', 'RESTAURANT', 'WHOLESALER') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Role must be FARMER, RESTAURANT or WHOLESALER';
    END IF;
END //

-- CREATE: validate, then let the finance module create the trader and wallet.
-- A contact that is already used fails on the UNIQUE key.
CREATE PROCEDURE create_trader(
    IN p_name VARCHAR(100), IN p_contact VARCHAR(100), IN p_role VARCHAR(20),
    IN p_starting_money DECIMAL(12,2), OUT p_trader_id INT)
BEGIN
    SET p_trader_id = NULL;
    CALL check_trader_details(p_name, p_contact, p_role);
    IF p_starting_money IS NULL OR p_starting_money < 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Starting money cannot be negative';
    END IF;

    CALL register_trader(TRIM(p_name), TRIM(p_contact), p_role, p_starting_money);

    SELECT trader_id INTO p_trader_id FROM trader WHERE contact = TRIM(p_contact);
END //

-- READ: one trader with their wallet (no row if the ID does not exist)
CREATE PROCEDURE get_trader(IN p_trader_id INT)
BEGIN
    SELECT t.trader_id, t.name, t.contact, t.role,
           w.available_balance, w.reserved_balance
    FROM trader t
    LEFT JOIN wallet w ON w.trader_id = t.trader_id
    WHERE t.trader_id = p_trader_id;
END //

-- UPDATE: change the trader's details. Money only moves through finance.
CREATE PROCEDURE update_trader(
    IN p_trader_id INT, IN p_name VARCHAR(100),
    IN p_contact VARCHAR(100), IN p_role VARCHAR(20))
BEGIN
    DECLARE v_id INT;

    CALL check_trader_details(p_name, p_contact, p_role);

    -- Look first: UPDATE reports 0 rows both for a missing trader
    -- and for a trader whose details did not change.
    SELECT trader_id INTO v_id FROM trader WHERE trader_id = p_trader_id FOR UPDATE;
    IF v_id IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Trader not found';
    END IF;

    UPDATE trader
    SET name = TRIM(p_name), contact = TRIM(p_contact), role = p_role
    WHERE trader_id = p_trader_id;
END //

-- DELETE: only for traders with no orders and no stock, so trading history
-- is never lost. Two rows go (wallet, then trader), so use a transaction.
CREATE PROCEDURE delete_trader(IN p_trader_id INT)
BEGIN
    DECLARE v_id INT;

    -- Locking the trader row also blocks new orders and lots for them,
    -- because their foreign key check needs this row.
    SELECT trader_id INTO v_id FROM trader WHERE trader_id = p_trader_id FOR UPDATE;
    IF v_id IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Trader not found';
    END IF;

    -- FOR SHARE reads the latest committed rows, not an older snapshot
    IF EXISTS (SELECT 1 FROM market_order WHERE trader_id = p_trader_id FOR SHARE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Trader has orders and cannot be deleted';
    END IF;
    IF EXISTS (SELECT 1 FROM inventory_lot WHERE owner_id = p_trader_id FOR SHARE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Trader has stock and cannot be deleted';
    END IF;

    DELETE FROM wallet WHERE trader_id = p_trader_id;
    DELETE FROM trader WHERE trader_id = p_trader_id;
END //

DELIMITER ;
