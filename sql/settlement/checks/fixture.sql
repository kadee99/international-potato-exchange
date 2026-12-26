-- Seed only the isolated settlement test database after all module procedures.
CALL register_trader('Buyer','buyer@example.test','RESTAURANT',1000);
CALL register_trader('Seller','seller@example.test','FARMER',0);
CALL reserve_funds(1,800);
INSERT INTO potato_variety(name,quality_specification) VALUES ('Russet','A'),('Yukon','A');
INSERT INTO warehouse(name,location,capacity_kg) VALUES ('Depot','Test',500);
INSERT INTO inventory_lot(owner_id,variety_id,warehouse_id,reserved_kg) VALUES (2,1,1,100);
INSERT INTO market_order(trader_id,variety_id,lot_id,side,limit_price,original_kg,remaining_kg)
    VALUES (2,1,1,'SELL',6,100,100), (1,1,NULL,'BUY',8,100,100);
