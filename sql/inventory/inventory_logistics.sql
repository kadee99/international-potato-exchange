-- Inventory and logistics: triggers and stored procedures (Hassan Ghazi)
-- Load AFTER sql/schema, sql/finance and sql/seed: the seed inserts finished
-- shipments directly, which these triggers would reject.

DROP TRIGGER IF EXISTS trg_lot_capacity_ins;
DROP TRIGGER IF EXISTS trg_lot_capacity_upd;
DROP TRIGGER IF EXISTS trg_warehouse_shrink;
DROP TRIGGER IF EXISTS trg_shipment_qty_ins;
DROP TRIGGER IF EXISTS trg_shipment_qty_upd;
DROP TRIGGER IF EXISTS trg_event_order;
DROP TRIGGER IF EXISTS trg_event_status;
DROP TRIGGER IF EXISTS trg_event_no_update;
DROP TRIGGER IF EXISTS trg_event_no_delete;
DROP PROCEDURE IF EXISTS sp_reserve_stock;
DROP PROCEDURE IF EXISTS sp_release_stock;
DROP PROCEDURE IF EXISTS sp_transfer_ownership;
DROP PROCEDURE IF EXISTS sp_create_shipment;
DROP PROCEDURE IF EXISTS sp_add_shipment_event;

DELIMITER //

-- Capacity: lock the warehouse row, then use a LOCKING read for the total so that
-- a transaction with an older snapshot still sees stock committed by others.
CREATE TRIGGER trg_lot_capacity_ins BEFORE INSERT ON inventory_lot FOR EACH ROW
BEGIN
  DECLARE cap, used BIGINT;
  SELECT capacity_kg INTO cap FROM warehouse
   WHERE warehouse_id = NEW.warehouse_id FOR UPDATE;
  SELECT COALESCE(SUM(available_kg + reserved_kg), 0) INTO used FROM inventory_lot
   WHERE warehouse_id = NEW.warehouse_id FOR SHARE;
  IF used + NEW.available_kg + NEW.reserved_kg > cap THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-INV: Warehouse capacity exceeded';
  END IF;
END//

CREATE TRIGGER trg_lot_capacity_upd BEFORE UPDATE ON inventory_lot FOR EACH ROW
BEGIN
  DECLARE cap, used, growth BIGINT;
  IF NEW.owner_id <> OLD.owner_id OR NEW.variety_id <> OLD.variety_id
     OR NEW.warehouse_id <> OLD.warehouse_id THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-INV: Lot owner, variety and warehouse cannot change';
  END IF;
  SET growth = (CAST(NEW.available_kg AS SIGNED) + CAST(NEW.reserved_kg AS SIGNED))
             - (CAST(OLD.available_kg AS SIGNED) + CAST(OLD.reserved_kg AS SIGNED));
  -- Reserving or releasing does not change the total, so it needs no warehouse lock.
  IF growth > 0 THEN
    SELECT capacity_kg INTO cap FROM warehouse
     WHERE warehouse_id = NEW.warehouse_id FOR UPDATE;
    SELECT SUM(available_kg + reserved_kg) INTO used FROM inventory_lot
     WHERE warehouse_id = NEW.warehouse_id FOR SHARE;
    IF used + growth > cap THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-INV: Warehouse capacity exceeded';
    END IF;
  END IF;
END//

CREATE TRIGGER trg_warehouse_shrink BEFORE UPDATE ON warehouse FOR EACH ROW
BEGIN
  DECLARE used BIGINT;
  IF NEW.capacity_kg < OLD.capacity_kg THEN
    SELECT COALESCE(SUM(available_kg + reserved_kg), 0) INTO used FROM inventory_lot
     WHERE warehouse_id = OLD.warehouse_id FOR SHARE;
    IF used > NEW.capacity_kg THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-INV: Capacity is below current stock';
    END IF;
  END IF;
END//

-- Shipments of one trade may not add up to more than the traded quantity.
CREATE TRIGGER trg_shipment_qty_ins BEFORE INSERT ON shipment FOR EACH ROW
BEGIN
  DECLARE traded, shipped BIGINT;
  IF NEW.status <> 'PENDING' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-INV: A new shipment must be PENDING';
  END IF;
  SELECT quantity_kg INTO traded FROM trade WHERE trade_id = NEW.trade_id FOR UPDATE;
  SELECT COALESCE(SUM(quantity_kg), 0) INTO shipped FROM shipment
   WHERE trade_id = NEW.trade_id AND status <> 'CANCELLED' FOR SHARE;
  IF shipped + NEW.quantity_kg > traded THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-INV: Shipments exceed traded quantity';
  END IF;
END//

CREATE TRIGGER trg_shipment_qty_upd BEFORE UPDATE ON shipment FOR EACH ROW
BEGIN
  DECLARE traded, shipped BIGINT;
  IF NEW.trade_id <> OLD.trade_id THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-INV: A shipment cannot move to another trade';
  END IF;
  IF NEW.quantity_kg > OLD.quantity_kg THEN
    SELECT quantity_kg INTO traded FROM trade WHERE trade_id = NEW.trade_id FOR UPDATE;
    SELECT SUM(quantity_kg) INTO shipped FROM shipment
     WHERE trade_id = NEW.trade_id AND status <> 'CANCELLED' FOR SHARE;
    IF shipped - OLD.quantity_kg + NEW.quantity_kg > traded THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-INV: Shipments exceed traded quantity';
    END IF;
  END IF;
END//

-- CREATED (optional) or CANCELLED only before dispatch; then DISPATCHED,
-- any number of IN_TRANSIT, DELIVERED. Times never go backwards.
CREATE TRIGGER trg_event_order BEFORE INSERT ON shipment_event FOR EACH ROW
BEGIN
  DECLARE state VARCHAR(12);
  DECLARE last_at, traded_at DATETIME(6);
  SELECT s.status, tr.executed_at INTO state, traded_at
    FROM shipment s JOIN trade tr ON tr.trade_id = s.trade_id
   WHERE s.shipment_id = NEW.shipment_id FOR UPDATE;
  SELECT MAX(occurred_at) INTO last_at FROM shipment_event
   WHERE shipment_id = NEW.shipment_id FOR SHARE;
  IF NOT ((state = 'PENDING' AND NEW.event_type = 'CREATED' AND last_at IS NULL) OR
          (state = 'PENDING' AND NEW.event_type IN ('DISPATCHED','CANCELLED')) OR
          (state = 'DISPATCHED' AND NEW.event_type IN ('IN_TRANSIT','DELIVERED'))) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-INV: Invalid event for shipment status';
  END IF;
  IF NEW.occurred_at < last_at OR NEW.occurred_at < traded_at THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-INV: Event is earlier than the trade or previous event';
  END IF;
END//

CREATE TRIGGER trg_event_status AFTER INSERT ON shipment_event FOR EACH ROW
BEGIN
  IF NEW.event_type IN ('DISPATCHED','DELIVERED','CANCELLED') THEN
    UPDATE shipment SET status = NEW.event_type WHERE shipment_id = NEW.shipment_id;
  END IF;
END//

CREATE TRIGGER trg_event_no_update BEFORE UPDATE ON shipment_event FOR EACH ROW
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-INV: Shipment events are append-only'//
CREATE TRIGGER trg_event_no_delete BEFORE DELETE ON shipment_event FOR EACH ROW
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-INV: Shipment events are append-only'//

DELIMITER ;

-- None of these commit, so order placement and settlement can call them
-- inside their own transaction and roll everything back together.
DELIMITER //

CREATE PROCEDURE sp_reserve_stock(IN p_lot INT UNSIGNED, IN p_owner INT UNSIGNED,
                                  IN p_variety INT UNSIGNED, IN p_kg INT)
BEGIN
  IF p_kg IS NULL OR p_kg <= 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-INV: Quantity must be positive';
  END IF;
  UPDATE inventory_lot
     SET available_kg = available_kg - p_kg, reserved_kg = reserved_kg + p_kg
   WHERE lot_id = p_lot AND owner_id = p_owner AND variety_id = p_variety
     AND available_kg >= p_kg;
  IF ROW_COUNT() <> 1 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-INV: Insufficient stock or wrong lot';
  END IF;
END//

CREATE PROCEDURE sp_release_stock(IN p_lot INT UNSIGNED, IN p_kg INT)
BEGIN
  IF p_kg IS NULL OR p_kg <= 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-INV: Quantity must be positive';
  END IF;
  UPDATE inventory_lot
     SET reserved_kg = reserved_kg - p_kg, available_kg = available_kg + p_kg
   WHERE lot_id = p_lot AND reserved_kg >= p_kg;
  IF ROW_COUNT() <> 1 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-INV: Release exceeds reserved stock';
  END IF;
END//

-- Move reserved stock from the seller's lot to a new buyer lot, same warehouse.
CREATE PROCEDURE sp_transfer_ownership(IN p_seller_lot INT UNSIGNED, IN p_buyer INT UNSIGNED,
                                       IN p_kg INT, OUT p_buyer_lot INT UNSIGNED)
BEGIN
  DECLARE v_owner, v_variety, v_warehouse INT UNSIGNED;
  DECLARE v_reserved BIGINT;
  -- Fails with "SAVEPOINT does not exist" if the caller has no open transaction.
  DECLARE EXIT HANDLER FOR 1305
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-INV: Call inside a transaction';
  SAVEPOINT ipe_txn_check;
  RELEASE SAVEPOINT ipe_txn_check;

  IF p_kg IS NULL OR p_kg <= 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-INV: Quantity must be positive';
  END IF;
  SELECT owner_id, variety_id, warehouse_id, reserved_kg
    INTO v_owner, v_variety, v_warehouse, v_reserved
    FROM inventory_lot WHERE lot_id = p_seller_lot FOR UPDATE;
  IF v_owner IS NULL OR v_reserved < p_kg THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-INV: Not enough reserved stock';
  END IF;
  IF v_owner = p_buyer THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'IPE-INV: Buyer already owns this lot';
  END IF;
  UPDATE inventory_lot SET reserved_kg = reserved_kg - p_kg WHERE lot_id = p_seller_lot;
  INSERT INTO inventory_lot (owner_id, variety_id, warehouse_id, available_kg)
  VALUES (p_buyer, v_variety, v_warehouse, p_kg);
  SET p_buyer_lot = LAST_INSERT_ID();
END//

CREATE PROCEDURE sp_create_shipment(IN p_trade INT UNSIGNED, IN p_kg INT,
                                    OUT p_shipment INT UNSIGNED)
BEGIN
  INSERT INTO shipment (trade_id, quantity_kg) VALUES (p_trade, p_kg);
  SET p_shipment = LAST_INSERT_ID();
END//

CREATE PROCEDURE sp_add_shipment_event(IN p_shipment INT UNSIGNED, IN p_type VARCHAR(12),
                                       IN p_at DATETIME(6), IN p_details VARCHAR(255))
BEGIN
  INSERT INTO shipment_event (shipment_id, event_type, occurred_at, details)
  VALUES (p_shipment, p_type, p_at, p_details);
END//

DELIMITER ;
