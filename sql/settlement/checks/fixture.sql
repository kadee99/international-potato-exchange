-- Disposable test database only. CREATE fails if a real helper is already installed.
DELIMITER $$
CREATE PROCEDURE apply_order_fill(IN p_id INT, IN p_kg INT)
BEGIN
    UPDATE market_order
       SET status = IF(remaining_kg = p_kg, 'FILLED', 'PARTIALLY_FILLED'),
           remaining_kg = remaining_kg - p_kg
     WHERE order_id = p_id;
END$$
CREATE PROCEDURE transfer_reserved_stock(IN p_lot INT, IN p_owner INT, IN p_kg INT)
BEGIN
    UPDATE inventory_lot SET reserved_kg = reserved_kg - p_kg WHERE lot_id = p_lot;
    INSERT INTO inventory_lot(owner_id, variety_id, warehouse_id, available_kg)
        SELECT p_owner, variety_id, warehouse_id, p_kg FROM inventory_lot WHERE lot_id = p_lot;
END$$
DELIMITER ;

CALL register_trader('Buyer','buyer@example.test','RESTAURANT',1000);
CALL register_trader('Seller','seller@example.test','FARMER',0);
CALL reserve_funds(1,800);
INSERT INTO potato_variety(name,quality_specification) VALUES ('Russet','A'),('Yukon','A');
INSERT INTO warehouse(name,location,capacity_kg) VALUES ('Depot','Test',500);
INSERT INTO inventory_lot(owner_id,variety_id,warehouse_id,reserved_kg) VALUES (2,1,1,100);
INSERT INTO market_order(trader_id,variety_id,lot_id,side,limit_price,original_kg,remaining_kg)
    VALUES (2,1,1,'SELL',6,100,100), (1,1,NULL,'BUY',8,100,100);
