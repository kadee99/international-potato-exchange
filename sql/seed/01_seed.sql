-- IPE sample data (all people, businesses and amounts are made up)
-- Owner: Bilal Ghazi
-- Load into an EMPTY database after sql/schema/01_schema.sql.
-- To start again, reload the schema first (it drops every table).
--
-- IDs and dates are fixed so the result is the same every time.
-- Ledger rows and wallet balances are calculated from the orders and trades
-- at the end, so they cannot disagree with them.

START TRANSACTION;

INSERT INTO trader (trader_id, name, contact, role) VALUES
    (1,  'Rana Farms',            'sales@ranafarms.example',      'FARMER'),
    (2,  'Hunza Terrace Growers', 'hello@hunzaterrace.example',   'FARMER'),
    (3,  'Okara Valley Farm',     'office@okaravalley.example',   'FARMER'),
    (4,  'Skardu Highland Farm',  'contact@skarduhigh.example',   'FARMER'),
    (5,  'Cheap Spuds Co',        'bulk@cheapspuds.example',      'FARMER'),
    (6,  'Spud Bistro',           'orders@spudbistro.example',    'RESTAURANT'),
    (7,  'Fry Junction',          'kitchen@fryjunction.example',  'RESTAURANT'),
    (8,  'The Mash House',        'chef@mashhouse.example',       'RESTAURANT'),
    (9,  'Cafe Aloo',             'manager@cafealoo.example',     'RESTAURANT'),
    (10, 'Punjab Produce Traders','desk@punjabproduce.example',   'WHOLESALER'),
    (11, 'Indus Wholesale',       'buying@induswholesale.example','WHOLESALER'),
    (12, 'Capital Foods Supply',  'trade@capitalfoods.example',   'WHOLESALER'),
    (13, 'Swat Seedling Farm',    'info@swatseedling.example',    'FARMER');  -- new, no activity yet

-- Balances are filled in at the end
INSERT INTO wallet (wallet_id, trader_id, opening_balance, available_balance) VALUES
    (1, 1, 20000, 0),   (2, 2, 15000, 0),   (3, 3, 18000, 0),   (4, 4, 12000, 0),
    (5, 5, 5000, 0),    (6, 6, 60000, 0),   (7, 7, 50000, 0),   (8, 8, 40000, 0),
    (9, 9, 30000, 0),   (10, 10, 150000, 0),(11, 11, 120000, 0),(12, 12, 100000, 0),
    (13, 13, 8000, 0);

INSERT INTO potato_variety (variety_id, name, quality_specification) VALUES
    (1,  'Russet Burbank', 'Grade A, 170 g or more, high starch, for fries and baking'),
    (2,  'Yukon Gold',     'Grade A, yellow flesh, 50-80 mm, no greening'),
    (3,  'Maris Piper',    'Grade A, dry matter 20 percent or more, for chips'),
    (4,  'King Edward',    'Grade A, floury, washed, under 2 percent defects'),
    (5,  'Kennebec',       'Grade B, thin skin, for crisps'),
    (6,  'Fingerling Mix', 'Premium, 25-40 mm, hand sorted'),
    (7,  'Red Pontiac',    'Grade A, red skin, waxy, for boiling'),
    (8,  'Desiree',        'Grade A, red skin, 45-75 mm, all purpose'),
    (9,  'Charlotte',      'Premium salad potato, 30-50 mm, waxy'),
    (10, 'Purple Majesty', 'Premium, solid purple flesh, 40-60 mm');

INSERT INTO warehouse (warehouse_id, name, location, capacity_kg) VALUES
    (1,  'Okara Cold Store',       'Okara',      20000),
    (2,  'Hunza Storage',          'Aliabad',     5000),
    (3,  'Sahiwal Depot',          'Sahiwal',    10000),
    (4,  'Skardu Cold House',      'Skardu',      4000),
    (5,  'Lahore Bulk Terminal',   'Lahore',     50000),
    (6,  'Gilgit Fresh Store',     'Gilgit',      2000),
    (7,  'Islamabad Hub',          'Islamabad',   8000),
    (8,  'Rawalpindi Warehouse',   'Rawalpindi',  6000),
    (9,  'Abbottabad Store',       'Abbottabad',  3000),
    (10, 'Karachi Port Warehouse', 'Karachi',    40000);

-- reserved_kg = what the lot's open sell orders still have to deliver
INSERT INTO inventory_lot (lot_id, owner_id, variety_id, warehouse_id, available_kg, reserved_kg) VALUES
    -- farmers' own stock
    (1,  1,  1,  1, 800,  0),
    (2,  2,  2,  2, 500,  300),
    (3,  3,  3,  3, 700,  0),
    (4,  4,  4,  4, 200,  350),
    (5,  5,  1,  5, 2000, 9500),
    (6,  1,  5,  1, 300,  0),
    (7,  2,  6,  6, 70,   30),
    (8,  3,  7,  3, 450,  0),
    (9,  4,  8,  7, 100,  400),
    (10, 5,  9,  8, 250,  100),
    (11, 4,  10, 9, 350,  0),
    -- stock bought in the trades below
    (12, 6,  1,  1, 200,  0),
    (13, 10, 1,  5, 500,  0),
    (14, 7,  2,  2, 400,  0),
    (15, 11, 2,  2, 300,  0),
    (16, 10, 3,  3, 800,  0),
    (17, 8,  4,  4, 250,  0),
    (18, 12, 5,  1, 300,  200),
    (19, 9,  6,  6, 120,  0),
    (20, 11, 7,  3, 700,  0),
    (21, 6,  9,  8, 200,  0);

INSERT INTO market_order
    (order_id, trader_id, variety_id, lot_id, side, status, limit_price, original_kg, remaining_kg, placed_at) VALUES
    (1,  2,  2,  2,    'SELL', 'PARTIALLY_FILLED', 60.00, 1000,  300,  '2026-12-14 09:00:00'),
    (2,  7,  2,  NULL, 'BUY',  'FILLED',           62.00, 400,   0,    '2026-12-14 09:20:00'),
    (3,  11, 2,  NULL, 'BUY',  'FILLED',           60.00, 300,   0,    '2026-12-14 10:05:00'),
    (4,  3,  3,  3,    'SELL', 'FILLED',           45.00, 800,   0,    '2026-12-14 11:00:00'),
    (5,  10, 3,  NULL, 'BUY',  'PARTIALLY_FILLED', 46.00, 1200,  400,  '2026-12-14 11:30:00'),
    (6,  4,  4,  4,    'SELL', 'PARTIALLY_FILLED', 50.00, 600,   350,  '2026-12-15 09:00:00'),
    (7,  8,  4,  NULL, 'BUY',  'FILLED',           52.00, 250,   0,    '2026-12-15 09:45:00'),
    (8,  1,  5,  6,    'SELL', 'FILLED',           40.00, 500,   0,    '2026-12-15 10:00:00'),
    (9,  12, 5,  NULL, 'BUY',  'FILLED',           40.00, 500,   0,    '2026-12-15 10:30:00'),
    (10, 2,  6,  7,    'SELL', 'PARTIALLY_FILLED', 95.00, 150,   30,   '2026-12-15 12:00:00'),
    (11, 9,  6,  NULL, 'BUY',  'FILLED',           98.00, 120,   0,    '2026-12-15 12:15:00'),
    (12, 3,  7,  8,    'SELL', 'FILLED',           42.00, 700,   0,    '2026-12-16 09:00:00'),
    (13, 11, 7,  NULL, 'BUY',  'FILLED',           43.00, 700,   0,    '2026-12-16 09:10:00'),
    (14, 5,  9,  10,   'SELL', 'PARTIALLY_FILLED', 55.00, 300,   100,  '2026-12-16 11:00:00'),
    (15, 6,  9,  NULL, 'BUY',  'FILLED',           56.00, 200,   0,    '2026-12-16 11:40:00'),
    (16, 12, 5,  18,   'SELL', 'OPEN',             47.00, 200,   200,  '2026-12-17 09:00:00'),
    (17, 4,  8,  9,    'SELL', 'OPEN',             48.00, 400,   400,  '2026-12-17 09:30:00'),
    (18, 12, 8,  NULL, 'BUY',  'OPEN',             44.00, 600,   600,  '2026-12-17 10:00:00'),
    (19, 4,  10, 11,   'SELL', 'CANCELLED',        99.00, 200,   200,  '2026-12-17 11:00:00'),
    (20, 9,  10, NULL, 'BUY',  'CANCELLED',        90.00, 100,   100,  '2026-12-17 11:20:00'),
    -- The Great Spud Crash: Russet sells at 80, then a huge offer arrives at 30
    (21, 1,  1,  1,    'SELL', 'FILLED',           80.00, 200,   0,    '2026-12-18 08:50:00'),
    (22, 6,  1,  NULL, 'BUY',  'FILLED',           82.00, 200,   0,    '2026-12-18 09:00:00'),
    (23, 7,  1,  NULL, 'BUY',  'OPEN',             29.00, 300,   300,  '2026-12-18 09:05:00'),
    (24, 5,  1,  5,    'SELL', 'PARTIALLY_FILLED', 30.00, 10000, 9500, '2026-12-18 09:10:00'),
    (25, 10, 1,  NULL, 'BUY',  'FILLED',           31.00, 500,   0,    '2026-12-18 09:15:00'),
    (26, 8,  2,  NULL, 'BUY',  'OPEN',             57.00, 150,   150,  '2026-12-18 10:00:00');

INSERT INTO trade (trade_id, buy_order_id, sell_order_id, execution_price, quantity_kg, executed_at) VALUES
    (1,  2,  1,  60.00, 400, '2026-12-14 09:20:00'),
    (2,  3,  1,  60.00, 300, '2026-12-14 10:05:00'),
    (3,  5,  4,  45.00, 800, '2026-12-14 11:30:00'),
    (4,  7,  6,  50.00, 250, '2026-12-15 09:45:00'),
    (5,  9,  8,  40.00, 500, '2026-12-15 10:30:00'),
    (6,  11, 10, 95.00, 120, '2026-12-15 12:15:00'),
    (7,  13, 12, 42.00, 400, '2026-12-16 09:10:00'),
    (8,  13, 12, 42.50, 300, '2026-12-16 09:40:00'),
    (9,  15, 14, 55.00, 200, '2026-12-16 11:40:00'),
    (10, 22, 21, 80.00, 200, '2026-12-18 09:00:00'),
    (11, 25, 24, 30.00, 500, '2026-12-18 09:15:00');

-- A trade can be split over several shipments, or not shipped in full yet
INSERT INTO shipment (shipment_id, trade_id, quantity_kg, status) VALUES
    (1,  1,  250, 'DELIVERED'),
    (2,  1,  150, 'DELIVERED'),
    (3,  2,  300, 'DELIVERED'),
    (4,  3,  500, 'DELIVERED'),
    (5,  3,  300, 'DISPATCHED'),
    (6,  4,  250, 'DELIVERED'),
    (7,  5,  500, 'DISPATCHED'),
    (8,  6,  120, 'DELIVERED'),
    (9,  7,  400, 'DISPATCHED'),
    (10, 9,  100, 'DISPATCHED'),
    (11, 10, 200, 'PENDING'),
    (12, 11, 300, 'PENDING');

INSERT INTO shipment_event (event_id, shipment_id, event_type, occurred_at, details) VALUES
    (1,  1,  'DISPATCHED', '2026-12-14 14:00:00', 'Left Hunza Storage'),
    (2,  1,  'IN_TRANSIT', '2026-12-14 20:00:00', 'Passed Gilgit checkpoint'),
    (3,  1,  'DELIVERED',  '2026-12-15 13:00:00', 'Received by Fry Junction'),
    (4,  2,  'DISPATCHED', '2026-12-15 08:00:00', 'Left Hunza Storage'),
    (5,  2,  'DELIVERED',  '2026-12-16 10:00:00', 'Received by Fry Junction'),
    (6,  3,  'DISPATCHED', '2026-12-15 08:30:00', 'Left Hunza Storage'),
    (7,  3,  'DELIVERED',  '2026-12-16 15:00:00', 'Received by Indus Wholesale'),
    (8,  4,  'DISPATCHED', '2026-12-15 07:00:00', 'Left Sahiwal Depot'),
    (9,  4,  'DELIVERED',  '2026-12-15 12:00:00', 'Received by Punjab Produce Traders'),
    (10, 5,  'DISPATCHED', '2026-12-17 07:00:00', 'Left Sahiwal Depot'),
    (11, 6,  'DISPATCHED', '2026-12-16 06:00:00', 'Left Skardu Cold House'),
    (12, 6,  'IN_TRANSIT', '2026-12-16 18:00:00', 'Delayed by snow near Chilas'),
    (13, 6,  'DELIVERED',  '2026-12-17 16:00:00', 'Received by The Mash House'),
    (14, 7,  'DISPATCHED', '2026-12-17 08:00:00', 'Left Okara Cold Store'),
    (15, 7,  'IN_TRANSIT', '2026-12-17 13:00:00', 'On the motorway to Islamabad'),
    (16, 8,  'DISPATCHED', '2026-12-16 07:00:00', 'Left Gilgit Fresh Store'),
    (17, 8,  'DELIVERED',  '2026-12-17 09:00:00', 'Received by Cafe Aloo'),
    (18, 9,  'DISPATCHED', '2026-12-18 07:30:00', 'Left Sahiwal Depot'),
    (19, 10, 'DISPATCHED', '2026-12-18 08:00:00', 'Left Rawalpindi Warehouse');

-- Ledger: one DEBIT (buyer) and one CREDIT (seller) for every trade
INSERT INTO ledger_entry (wallet_id, trade_id, entry_type, amount, recorded_at)
SELECT w.wallet_id, t.trade_id, 'DEBIT', t.quantity_kg * t.execution_price, t.executed_at
FROM trade t
JOIN market_order o ON o.order_id = t.buy_order_id
JOIN wallet w       ON w.trader_id = o.trader_id
UNION ALL
SELECT w.wallet_id, t.trade_id, 'CREDIT', t.quantity_kg * t.execution_price, t.executed_at
FROM trade t
JOIN market_order o ON o.order_id = t.sell_order_id
JOIN wallet w       ON w.trader_id = o.trader_id
ORDER BY 2, 3;

-- Wallets: reserved  = money still locked by open buy orders
--          available = opening + credits - debits - reserved
UPDATE wallet w
LEFT JOIN (SELECT trader_id, SUM(remaining_kg * limit_price) AS locked
           FROM market_order
           WHERE side = 'BUY' AND status IN ('OPEN', 'PARTIALLY_FILLED')
           GROUP BY trader_id) b ON b.trader_id = w.trader_id
LEFT JOIN (SELECT wallet_id, SUM(IF(entry_type = 'CREDIT', amount, -amount)) AS net
           FROM ledger_entry GROUP BY wallet_id) l ON l.wallet_id = w.wallet_id
SET w.reserved_balance  = IFNULL(b.locked, 0),
    w.available_balance = w.opening_balance + IFNULL(l.net, 0) - IFNULL(b.locked, 0);

COMMIT;
