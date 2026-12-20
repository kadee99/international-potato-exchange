-- =====================================================================
-- IPE finance module: wallets, fund reservations and ledger postings
-- Owner: Jyotish Kumar
-- Load after sql/schema/01_schema.sql
--
-- TRANSACTION CONTRACT
--   None of these routines starts, commits or rolls back a transaction.
--   The caller (order engine or settlement) wraps them in its own
--   START TRANSACTION ... COMMIT and rolls back if any routine raises an
--   error. Every routine locks the wallet rows it changes with
--   SELECT ... FOR UPDATE, so two sessions can never spend the same funds.
--
--   All business-rule failures raise SQLSTATE '45000' with a message
--   starting with 'IPE-FIN:'.
--
-- Money rules
--   wallet total             = available_balance + reserved_balance
--   buy order reservation    = remaining_kg * limit_price
--   trade amount             = quantity_kg * execution_price
--   reservation moves (reserve/release) never change the total;
--   only settlement does, and it always posts one DEBIT + one CREDIT.
-- =====================================================================

DROP PROCEDURE IF EXISTS sp_open_wallet;
DROP PROCEDURE IF EXISTS sp_register_trader;
DROP PROCEDURE IF EXISTS sp_reserve_funds;
DROP PROCEDURE IF EXISTS sp_release_funds;
DROP PROCEDURE IF EXISTS sp_settle_trade_funds;
DROP FUNCTION  IF EXISTS fn_wallet_ledger_balance;
DROP FUNCTION  IF EXISTS fn_trade_amount;
DROP TRIGGER   IF EXISTS trg_ledger_entry_no_update;
DROP TRIGGER   IF EXISTS trg_ledger_entry_no_delete;
DROP TRIGGER   IF EXISTS trg_wallet_guard_update;

DELIMITER $$

-- ---------------------------------------------------------------------
-- fn_trade_amount: PKR value of a fill, rounded to paisa
-- ---------------------------------------------------------------------
CREATE FUNCTION fn_trade_amount(p_quantity_kg INT UNSIGNED, p_price DECIMAL(10,2))
RETURNS DECIMAL(14,2)
DETERMINISTIC NO SQL
BEGIN
    RETURN ROUND(p_quantity_kg * p_price, 2);
END$$

-- ---------------------------------------------------------------------
-- fn_wallet_ledger_balance: what the wallet total SHOULD be according
-- to the ledger: opening allocation + credits - debits.
-- Used by reconciliation queries and tests.
-- ---------------------------------------------------------------------
CREATE FUNCTION fn_wallet_ledger_balance(p_wallet_id INT UNSIGNED)
RETURNS DECIMAL(14,2)
READS SQL DATA
BEGIN
    DECLARE v_opening DECIMAL(14,2);
    DECLARE v_net     DECIMAL(14,2);

    SELECT opening_balance INTO v_opening
      FROM wallet WHERE wallet_id = p_wallet_id;

    SELECT COALESCE(SUM(CASE entry_type WHEN 'CREDIT' THEN amount ELSE -amount END), 0)
      INTO v_net
      FROM ledger_entry WHERE wallet_id = p_wallet_id;

    RETURN v_opening + v_net;
END$$

-- ---------------------------------------------------------------------
-- sp_open_wallet: create the single PKR wallet for a trader.
-- Called inside the same transaction that creates the trader.
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_open_wallet(
    IN  p_trader_id       INT UNSIGNED,
    IN  p_opening_balance DECIMAL(14,2),
    OUT p_wallet_id       INT UNSIGNED)
MODIFIES SQL DATA
BEGIN
    IF p_opening_balance IS NULL OR p_opening_balance < 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-FIN: opening balance must be zero or positive';
    END IF;

    IF NOT EXISTS (SELECT 1 FROM trader WHERE trader_id = p_trader_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-FIN: trader does not exist';
    END IF;

    IF EXISTS (SELECT 1 FROM wallet WHERE trader_id = p_trader_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-FIN: trader already has a wallet';
    END IF;

    INSERT INTO wallet (trader_id, opening_balance, available_balance, reserved_balance)
    VALUES (p_trader_id, p_opening_balance, p_opening_balance, 0.00);

    SET p_wallet_id = LAST_INSERT_ID();
END$$

-- ---------------------------------------------------------------------
-- sp_register_trader: trader + wallet as one unit (proposal §6).
-- Convenience wrapper for the traders module; it does not commit, so
-- the caller decides the transaction boundary:
--     START TRANSACTION;
--     CALL sp_register_trader('Ali Farms','ali@farm.pk','FARMER',500000,@t,@w);
--     COMMIT;
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_register_trader(
    IN  p_name            VARCHAR(100),
    IN  p_contact         VARCHAR(120),
    IN  p_role            VARCHAR(20),
    IN  p_opening_balance DECIMAL(14,2),
    OUT p_trader_id       INT UNSIGNED,
    OUT p_wallet_id       INT UNSIGNED)
MODIFIES SQL DATA
BEGIN
    INSERT INTO trader (name, contact, role) VALUES (p_name, p_contact, p_role);
    SET p_trader_id = LAST_INSERT_ID();
    CALL sp_open_wallet(p_trader_id, p_opening_balance, p_wallet_id);
END$$

-- ---------------------------------------------------------------------
-- sp_reserve_funds: move funds available -> reserved (placing a BUY).
-- Rejects if the trader cannot cover the amount (FR-6).
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_reserve_funds(
    IN p_trader_id INT UNSIGNED,
    IN p_amount    DECIMAL(14,2))
MODIFIES SQL DATA
BEGIN
    DECLARE v_wallet_id INT UNSIGNED;
    DECLARE v_available DECIMAL(14,2);

    IF p_amount IS NULL OR p_amount <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-FIN: reservation amount must be positive';
    END IF;

    SELECT wallet_id, available_balance INTO v_wallet_id, v_available
      FROM wallet WHERE trader_id = p_trader_id
       FOR UPDATE;

    IF v_wallet_id IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-FIN: trader has no wallet';
    END IF;

    IF v_available < p_amount THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-FIN: insufficient available funds';
    END IF;

    UPDATE wallet
       SET available_balance = available_balance - p_amount,
           reserved_balance  = reserved_balance  + p_amount
     WHERE wallet_id = v_wallet_id;
END$$

-- ---------------------------------------------------------------------
-- sp_release_funds: move funds reserved -> available (cancel / expiry of
-- the unfilled part of a BUY order).
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_release_funds(
    IN p_trader_id INT UNSIGNED,
    IN p_amount    DECIMAL(14,2))
MODIFIES SQL DATA
BEGIN
    DECLARE v_wallet_id INT UNSIGNED;
    DECLARE v_reserved  DECIMAL(14,2);

    IF p_amount IS NULL OR p_amount <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-FIN: release amount must be positive';
    END IF;

    SELECT wallet_id, reserved_balance INTO v_wallet_id, v_reserved
      FROM wallet WHERE trader_id = p_trader_id
       FOR UPDATE;

    IF v_wallet_id IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-FIN: trader has no wallet';
    END IF;

    IF v_reserved < p_amount THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-FIN: release exceeds reserved funds';
    END IF;

    UPDATE wallet
       SET reserved_balance  = reserved_balance  - p_amount,
           available_balance = available_balance + p_amount
     WHERE wallet_id = v_wallet_id;
END$$

-- ---------------------------------------------------------------------
-- sp_settle_trade_funds: the money half of settling one trade (FR-8).
-- Kareem's settlement procedure calls this after inserting the trade row
-- and in the SAME transaction as the order and stock updates.
--
--   amount   = quantity_kg * execution_price
--   reserved = quantity_kg * buy limit_price   (what the BUY reserved
--                                               for this many kg)
--   buyer : reserved_balance  -= reserved
--           available_balance += reserved - amount   (price improvement
--                                                     refund, >= 0)
--   seller: available_balance += amount
--   ledger: DEBIT buyer wallet, CREDIT seller wallet, both = amount
--
-- Validations: trade exists and has no ledger postings yet; orders are
-- BUY and SELL respectively, same variety, different traders; execution
-- price between sell and buy limits; buyer has enough reserved funds.
-- Wallets are locked in wallet_id order to avoid deadlocks.
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_settle_trade_funds(IN p_trade_id INT UNSIGNED)
MODIFIES SQL DATA
BEGIN
    DECLARE v_qty          INT UNSIGNED;
    DECLARE v_price        DECIMAL(10,2);
    DECLARE v_buy_order    INT UNSIGNED;
    DECLARE v_sell_order   INT UNSIGNED;
    DECLARE v_buy_side     VARCHAR(4);
    DECLARE v_sell_side    VARCHAR(4);
    DECLARE v_buy_variety  INT UNSIGNED;
    DECLARE v_sell_variety INT UNSIGNED;
    DECLARE v_buy_limit    DECIMAL(10,2);
    DECLARE v_sell_limit   DECIMAL(10,2);
    DECLARE v_buyer        INT UNSIGNED;
    DECLARE v_seller       INT UNSIGNED;
    DECLARE v_buyer_wallet  INT UNSIGNED;
    DECLARE v_seller_wallet INT UNSIGNED;
    DECLARE v_buyer_reserved DECIMAL(14,2);
    DECLARE v_amount       DECIMAL(14,2);
    DECLARE v_reserved_cut DECIMAL(14,2);
    DECLARE v_locked       INT;

    SELECT buy_order_id, sell_order_id, quantity_kg, execution_price
      INTO v_buy_order, v_sell_order, v_qty, v_price
      FROM trade WHERE trade_id = p_trade_id
       FOR UPDATE;

    IF v_buy_order IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-FIN: trade does not exist';
    END IF;

    IF EXISTS (SELECT 1 FROM ledger_entry WHERE trade_id = p_trade_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-FIN: trade already has ledger postings';
    END IF;

    SELECT side, variety_id, limit_price, trader_id
      INTO v_buy_side, v_buy_variety, v_buy_limit, v_buyer
      FROM market_order WHERE order_id = v_buy_order;

    SELECT side, variety_id, limit_price, trader_id
      INTO v_sell_side, v_sell_variety, v_sell_limit, v_seller
      FROM market_order WHERE order_id = v_sell_order;

    IF v_buy_side <> 'BUY' OR v_sell_side <> 'SELL' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-FIN: trade order roles are not BUY/SELL';
    END IF;

    IF v_buy_variety <> v_sell_variety THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-FIN: trade orders are for different varieties';
    END IF;

    IF v_buyer = v_seller THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-FIN: self-trade is not allowed';
    END IF;

    IF v_price < v_sell_limit OR v_price > v_buy_limit THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-FIN: execution price outside order limits';
    END IF;

    SELECT wallet_id INTO v_buyer_wallet  FROM wallet WHERE trader_id = v_buyer;
    SELECT wallet_id INTO v_seller_wallet FROM wallet WHERE trader_id = v_seller;

    IF v_buyer_wallet IS NULL OR v_seller_wallet IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-FIN: buyer or seller has no wallet';
    END IF;

    -- lock both wallets in a fixed (ascending id) order
    SELECT wallet_id INTO v_locked FROM wallet
     WHERE wallet_id = LEAST(v_buyer_wallet, v_seller_wallet) FOR UPDATE;
    SELECT wallet_id INTO v_locked FROM wallet
     WHERE wallet_id = GREATEST(v_buyer_wallet, v_seller_wallet) FOR UPDATE;

    SELECT reserved_balance INTO v_buyer_reserved
      FROM wallet WHERE wallet_id = v_buyer_wallet;

    SET v_amount       = fn_trade_amount(v_qty, v_price);
    SET v_reserved_cut = fn_trade_amount(v_qty, v_buy_limit);

    IF v_buyer_reserved < v_reserved_cut THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-FIN: buyer reservation does not cover the trade';
    END IF;

    UPDATE wallet
       SET reserved_balance  = reserved_balance  - v_reserved_cut,
           available_balance = available_balance + (v_reserved_cut - v_amount)
     WHERE wallet_id = v_buyer_wallet;

    UPDATE wallet
       SET available_balance = available_balance + v_amount
     WHERE wallet_id = v_seller_wallet;

    INSERT INTO ledger_entry (wallet_id, trade_id, entry_type, amount)
    VALUES (v_buyer_wallet,  p_trade_id, 'DEBIT',  v_amount),
           (v_seller_wallet, p_trade_id, 'CREDIT', v_amount);
END$$

-- ---------------------------------------------------------------------
-- Ledger is append-only: corrections are new entries, never edits.
-- ---------------------------------------------------------------------
CREATE TRIGGER trg_ledger_entry_no_update
BEFORE UPDATE ON ledger_entry
FOR EACH ROW
BEGIN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-FIN: ledger entries are immutable';
END$$

CREATE TRIGGER trg_ledger_entry_no_delete
BEFORE DELETE ON ledger_entry
FOR EACH ROW
BEGIN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-FIN: ledger entries cannot be deleted';
END$$

-- ---------------------------------------------------------------------
-- Wallet guard: a wallet cannot be moved to another trader, and its
-- opening allocation is fixed once created (keeps the ledger
-- reconcilable: total = opening + credits - debits).
-- ---------------------------------------------------------------------
CREATE TRIGGER trg_wallet_guard_update
BEFORE UPDATE ON wallet
FOR EACH ROW
BEGIN
    IF NEW.trader_id <> OLD.trader_id THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-FIN: wallet owner cannot change';
    END IF;
    IF NEW.opening_balance <> OLD.opening_balance THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-FIN: opening balance cannot change';
    END IF;
END$$

DELIMITER ;
