-- International Potato Exchange (IPE) - database schema
-- Owner: Jyotish Kumar
-- MySQL 8. Run this file first, then the finance files.

DROP TABLE IF EXISTS shipment_event;
DROP TABLE IF EXISTS shipment;
DROP TABLE IF EXISTS ledger_entry;
DROP TABLE IF EXISTS trade;
DROP TABLE IF EXISTS market_order;
DROP TABLE IF EXISTS inventory_lot;
DROP TABLE IF EXISTS wallet;
DROP TABLE IF EXISTS warehouse;
DROP TABLE IF EXISTS potato_variety;
DROP TABLE IF EXISTS trader;

-- Farmers, restaurants and wholesalers
CREATE TABLE trader (
    trader_id  INT AUTO_INCREMENT PRIMARY KEY,
    name       VARCHAR(100) NOT NULL,
    contact    VARCHAR(100) NOT NULL UNIQUE,
    role       ENUM('FARMER', 'RESTAURANT', 'WHOLESALER') NOT NULL
);

-- One wallet per trader (trader_id is UNIQUE).
-- opening_balance = the simulated money the trader started with.
CREATE TABLE wallet (
    wallet_id          INT AUTO_INCREMENT PRIMARY KEY,
    trader_id          INT NOT NULL UNIQUE,
    opening_balance    DECIMAL(12,2) NOT NULL,
    available_balance  DECIMAL(12,2) NOT NULL,
    reserved_balance   DECIMAL(12,2) NOT NULL DEFAULT 0,
    FOREIGN KEY (trader_id) REFERENCES trader(trader_id),
    CHECK (opening_balance >= 0),
    CHECK (available_balance >= 0),
    CHECK (reserved_balance >= 0)
);

CREATE TABLE potato_variety (
    variety_id             INT AUTO_INCREMENT PRIMARY KEY,
    name                   VARCHAR(50) NOT NULL UNIQUE,
    quality_specification  VARCHAR(255) NOT NULL
);

CREATE TABLE warehouse (
    warehouse_id  INT AUTO_INCREMENT PRIMARY KEY,
    name          VARCHAR(100) NOT NULL,
    location      VARCHAR(100) NOT NULL,
    capacity_kg   INT NOT NULL,
    CHECK (capacity_kg > 0)
);

-- Stock of one variety, owned by one trader, kept in one warehouse
CREATE TABLE inventory_lot (
    lot_id        INT AUTO_INCREMENT PRIMARY KEY,
    owner_id      INT NOT NULL,
    variety_id    INT NOT NULL,
    warehouse_id  INT NOT NULL,
    available_kg  INT NOT NULL DEFAULT 0,
    reserved_kg   INT NOT NULL DEFAULT 0,
    FOREIGN KEY (owner_id)     REFERENCES trader(trader_id),
    FOREIGN KEY (variety_id)   REFERENCES potato_variety(variety_id),
    FOREIGN KEY (warehouse_id) REFERENCES warehouse(warehouse_id),
    CHECK (available_kg >= 0),
    CHECK (reserved_kg >= 0)
);

-- Buy and sell orders. (ORDER is a reserved word, so we use market_order.)
-- A BUY order has no lot; a SELL order must name the lot it sells from.
CREATE TABLE market_order (
    order_id      INT AUTO_INCREMENT PRIMARY KEY,
    trader_id     INT NOT NULL,
    variety_id    INT NOT NULL,
    lot_id        INT NULL,
    side          ENUM('BUY', 'SELL') NOT NULL,
    status        ENUM('OPEN', 'PARTIALLY_FILLED', 'FILLED', 'CANCELLED') NOT NULL DEFAULT 'OPEN',
    limit_price   DECIMAL(10,2) NOT NULL,
    original_kg   INT NOT NULL,
    remaining_kg  INT NOT NULL,
    placed_at     DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (trader_id)  REFERENCES trader(trader_id),
    FOREIGN KEY (variety_id) REFERENCES potato_variety(variety_id),
    FOREIGN KEY (lot_id)     REFERENCES inventory_lot(lot_id),
    CHECK (limit_price > 0),
    CHECK (original_kg > 0),
    CHECK (remaining_kg >= 0 AND remaining_kg <= original_kg),
    CHECK ((side = 'BUY' AND lot_id IS NULL) OR (side = 'SELL' AND lot_id IS NOT NULL))
);

-- One trade = one match between a buy order and a sell order
CREATE TABLE trade (
    trade_id         INT AUTO_INCREMENT PRIMARY KEY,
    buy_order_id     INT NOT NULL,
    sell_order_id    INT NOT NULL,
    execution_price  DECIMAL(10,2) NOT NULL,
    quantity_kg      INT NOT NULL,
    executed_at      DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (buy_order_id)  REFERENCES market_order(order_id),
    FOREIGN KEY (sell_order_id) REFERENCES market_order(order_id),
    CHECK (execution_price > 0),
    CHECK (quantity_kg > 0)
);

-- Every trade creates two ledger entries:
-- a DEBIT for the buyer and a CREDIT for the seller, same amount.
CREATE TABLE ledger_entry (
    entry_id     INT AUTO_INCREMENT PRIMARY KEY,
    wallet_id    INT NOT NULL,
    trade_id     INT NOT NULL,
    entry_type   ENUM('DEBIT', 'CREDIT') NOT NULL,
    amount       DECIMAL(12,2) NOT NULL,
    recorded_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (wallet_id) REFERENCES wallet(wallet_id),
    FOREIGN KEY (trade_id)  REFERENCES trade(trade_id),
    UNIQUE (trade_id, entry_type),   -- only one debit and one credit per trade
    CHECK (amount > 0)
);

CREATE TABLE shipment (
    shipment_id  INT AUTO_INCREMENT PRIMARY KEY,
    trade_id     INT NOT NULL,
    quantity_kg  INT NOT NULL,
    status       ENUM('PENDING', 'DISPATCHED', 'DELIVERED', 'CANCELLED') NOT NULL DEFAULT 'PENDING',
    FOREIGN KEY (trade_id) REFERENCES trade(trade_id),
    CHECK (quantity_kg > 0)
);

CREATE TABLE shipment_event (
    event_id     INT AUTO_INCREMENT PRIMARY KEY,
    shipment_id  INT NOT NULL,
    event_type   ENUM('CREATED', 'DISPATCHED', 'IN_TRANSIT', 'DELIVERED', 'CANCELLED') NOT NULL,
    occurred_at  DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    details      VARCHAR(255),
    FOREIGN KEY (shipment_id) REFERENCES shipment(shipment_id)
);

-- Indexes for the searches we run most often
CREATE INDEX idx_order_book    ON market_order (variety_id, side, status);
CREATE INDEX idx_ledger_wallet ON ledger_entry (wallet_id);
CREATE INDEX idx_trade_time    ON trade (executed_at);
