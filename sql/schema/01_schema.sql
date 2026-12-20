-- =====================================================================
-- International Potato Exchange (IPE) — relational schema
-- Owner: Jyotish Kumar (schema & finance)
-- Target: MySQL 8.0.16+ (InnoDB, CHECK constraints enforced)
--
-- Conventions (shared team contract)
--   * Quantities are whole kilograms            -> INT UNSIGNED
--   * Prices are PKR per kg                      -> DECIMAL(10,2)
--   * Wallet amounts / ledger amounts are PKR    -> DECIMAL(14,2)
--   * Timestamps keep microseconds so trades placed in the same second
--     still have a deterministic order          -> DATETIME(6)
--   * ORDER is a reserved word, so the table is market_order.
--
-- Load order: this file, then sql/finance/*.sql, then other modules.
-- =====================================================================

SET NAMES utf8mb4;
SET SESSION sql_mode = 'STRICT_ALL_TABLES,NO_ZERO_DATE,NO_ZERO_IN_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION';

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

-- ---------------------------------------------------------------------
-- TRADER: farmers, restaurants and wholesalers (FR-1)
-- ---------------------------------------------------------------------
CREATE TABLE trader (
    trader_id   INT UNSIGNED NOT NULL AUTO_INCREMENT,
    name        VARCHAR(100) NOT NULL,
    contact     VARCHAR(120) NOT NULL,
    role        ENUM('FARMER','RESTAURANT','WHOLESALER') NOT NULL,
    created_at  DATETIME(6)  NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    CONSTRAINT pk_trader          PRIMARY KEY (trader_id),
    CONSTRAINT uk_trader_contact  UNIQUE (contact),
    CONSTRAINT ck_trader_name     CHECK (CHAR_LENGTH(TRIM(name)) > 0)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- WALLET: exactly one simulated PKR wallet per trader (FR-4)
--   total = available_balance + reserved_balance
--   opening_balance is the simulated allocation at registration; it lets
--   the ledger be reconciled:  total = opening + credits - debits
-- ---------------------------------------------------------------------
CREATE TABLE wallet (
    wallet_id          INT UNSIGNED  NOT NULL AUTO_INCREMENT,
    trader_id          INT UNSIGNED  NOT NULL,
    opening_balance    DECIMAL(14,2) NOT NULL,
    available_balance  DECIMAL(14,2) NOT NULL,
    reserved_balance   DECIMAL(14,2) NOT NULL DEFAULT 0.00,
    created_at         DATETIME(6)   NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    updated_at         DATETIME(6)   NOT NULL DEFAULT CURRENT_TIMESTAMP(6)
                                     ON UPDATE CURRENT_TIMESTAMP(6),
    CONSTRAINT pk_wallet            PRIMARY KEY (wallet_id),
    CONSTRAINT uk_wallet_trader     UNIQUE (trader_id),
    CONSTRAINT fk_wallet_trader     FOREIGN KEY (trader_id) REFERENCES trader (trader_id)
                                    ON UPDATE RESTRICT ON DELETE RESTRICT,
    CONSTRAINT ck_wallet_opening    CHECK (opening_balance   >= 0),
    CONSTRAINT ck_wallet_available  CHECK (available_balance >= 0),
    CONSTRAINT ck_wallet_reserved   CHECK (reserved_balance  >= 0)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- POTATO_VARIETY: tradable varieties and quality specification (FR-2)
-- ---------------------------------------------------------------------
CREATE TABLE potato_variety (
    variety_id             INT UNSIGNED NOT NULL AUTO_INCREMENT,
    name                   VARCHAR(60)  NOT NULL,
    quality_specification  VARCHAR(500) NOT NULL,
    CONSTRAINT pk_potato_variety   PRIMARY KEY (variety_id),
    CONSTRAINT uk_variety_name     UNIQUE (name)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- WAREHOUSE: storage sites and their capacity (FR-2)
-- ---------------------------------------------------------------------
CREATE TABLE warehouse (
    warehouse_id  INT UNSIGNED NOT NULL AUTO_INCREMENT,
    name          VARCHAR(100) NOT NULL,
    location      VARCHAR(150) NOT NULL,
    capacity_kg   INT UNSIGNED NOT NULL,
    CONSTRAINT pk_warehouse          PRIMARY KEY (warehouse_id),
    CONSTRAINT uk_warehouse_name     UNIQUE (name),
    CONSTRAINT ck_warehouse_capacity CHECK (capacity_kg > 0)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- INVENTORY_LOT: stock of one variety, owned by one trader, in one
-- warehouse (FR-3). A sell order moves kg from available to reserved.
-- Warehouse capacity (sum over lots) is enforced by Hassan's trigger.
-- ---------------------------------------------------------------------
CREATE TABLE inventory_lot (
    lot_id        INT UNSIGNED NOT NULL AUTO_INCREMENT,
    owner_id      INT UNSIGNED NOT NULL,
    variety_id    INT UNSIGNED NOT NULL,
    warehouse_id  INT UNSIGNED NOT NULL,
    available_kg  INT UNSIGNED NOT NULL DEFAULT 0,
    reserved_kg   INT UNSIGNED NOT NULL DEFAULT 0,
    CONSTRAINT pk_inventory_lot    PRIMARY KEY (lot_id),
    CONSTRAINT fk_lot_owner        FOREIGN KEY (owner_id)     REFERENCES trader (trader_id)
                                   ON UPDATE RESTRICT ON DELETE RESTRICT,
    CONSTRAINT fk_lot_variety      FOREIGN KEY (variety_id)   REFERENCES potato_variety (variety_id)
                                   ON UPDATE RESTRICT ON DELETE RESTRICT,
    CONSTRAINT fk_lot_warehouse    FOREIGN KEY (warehouse_id) REFERENCES warehouse (warehouse_id)
                                   ON UPDATE RESTRICT ON DELETE RESTRICT,
    INDEX ix_lot_owner_variety     (owner_id, variety_id),
    INDEX ix_lot_warehouse         (warehouse_id),
    INDEX ix_lot_variety           (variety_id)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- MARKET_ORDER: buy and sell limit orders (FR-5, FR-6)
--   BUY  -> lot_id IS NULL; reserves remaining_kg * limit_price in wallet
--   SELL -> lot_id references exactly one seller-owned lot of the same
--           variety (ownership/variety match is checked by the order
--           engine when the order is placed and again at settlement).
--   FILLED  <=> remaining_kg = 0
-- ---------------------------------------------------------------------
CREATE TABLE market_order (
    order_id      INT UNSIGNED  NOT NULL AUTO_INCREMENT,
    trader_id     INT UNSIGNED  NOT NULL,
    variety_id    INT UNSIGNED  NOT NULL,
    lot_id        INT UNSIGNED  NULL,
    side          ENUM('BUY','SELL') NOT NULL,
    status        ENUM('OPEN','PARTIALLY_FILLED','FILLED','CANCELLED','EXPIRED')
                                NOT NULL DEFAULT 'OPEN',
    limit_price   DECIMAL(10,2) NOT NULL,
    original_kg   INT UNSIGNED  NOT NULL,
    remaining_kg  INT UNSIGNED  NOT NULL,
    placed_at     DATETIME(6)   NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    expires_at    DATETIME(6)   NULL,
    CONSTRAINT pk_market_order      PRIMARY KEY (order_id),
    CONSTRAINT fk_order_trader      FOREIGN KEY (trader_id)  REFERENCES trader (trader_id)
                                    ON UPDATE RESTRICT ON DELETE RESTRICT,
    CONSTRAINT fk_order_variety     FOREIGN KEY (variety_id) REFERENCES potato_variety (variety_id)
                                    ON UPDATE RESTRICT ON DELETE RESTRICT,
    CONSTRAINT fk_order_lot         FOREIGN KEY (lot_id)     REFERENCES inventory_lot (lot_id)
                                    ON UPDATE RESTRICT ON DELETE RESTRICT,
    CONSTRAINT ck_order_price       CHECK (limit_price > 0),
    CONSTRAINT ck_order_original    CHECK (original_kg > 0),
    CONSTRAINT ck_order_remaining   CHECK (remaining_kg <= original_kg),
    CONSTRAINT ck_order_side_lot    CHECK ((side = 'BUY'  AND lot_id IS NULL)
                                        OR (side = 'SELL' AND lot_id IS NOT NULL)),
    CONSTRAINT ck_order_filled      CHECK ((status = 'FILLED') = (remaining_kg = 0)),
    CONSTRAINT ck_order_expiry      CHECK (expires_at IS NULL OR expires_at > placed_at),
    -- order book lookup: best price, then oldest, for one variety and side
    INDEX ix_order_book             (variety_id, side, status, limit_price, placed_at),
    INDEX ix_order_trader_status    (trader_id, status),
    INDEX ix_order_lot              (lot_id)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- TRADE: one fill between a buy order and a sell order (FR-7)
-- ---------------------------------------------------------------------
CREATE TABLE trade (
    trade_id         INT UNSIGNED  NOT NULL AUTO_INCREMENT,
    buy_order_id     INT UNSIGNED  NOT NULL,
    sell_order_id    INT UNSIGNED  NOT NULL,
    execution_price  DECIMAL(10,2) NOT NULL,
    quantity_kg      INT UNSIGNED  NOT NULL,
    executed_at      DATETIME(6)   NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    CONSTRAINT pk_trade             PRIMARY KEY (trade_id),
    CONSTRAINT fk_trade_buy_order   FOREIGN KEY (buy_order_id)  REFERENCES market_order (order_id)
                                    ON UPDATE RESTRICT ON DELETE RESTRICT,
    CONSTRAINT fk_trade_sell_order  FOREIGN KEY (sell_order_id) REFERENCES market_order (order_id)
                                    ON UPDATE RESTRICT ON DELETE RESTRICT,
    CONSTRAINT ck_trade_distinct    CHECK (buy_order_id <> sell_order_id),
    CONSTRAINT ck_trade_price       CHECK (execution_price > 0),
    CONSTRAINT ck_trade_quantity    CHECK (quantity_kg > 0),
    INDEX ix_trade_buy_order        (buy_order_id),
    INDEX ix_trade_sell_order       (sell_order_id),
    INDEX ix_trade_executed_at      (executed_at)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- LEDGER_ENTRY: double-entry record of every settled trade (FR-4, FR-8)
--   Each trade has exactly one DEBIT (buyer) and one CREDIT (seller) of
--   the same positive amount = quantity_kg * execution_price.
--   Rows are append-only (see finance triggers).
-- ---------------------------------------------------------------------
CREATE TABLE ledger_entry (
    entry_id     BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    wallet_id    INT UNSIGNED    NOT NULL,
    trade_id     INT UNSIGNED    NOT NULL,
    entry_type   ENUM('DEBIT','CREDIT') NOT NULL,
    amount       DECIMAL(14,2)   NOT NULL,
    recorded_at  DATETIME(6)     NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    CONSTRAINT pk_ledger_entry         PRIMARY KEY (entry_id),
    CONSTRAINT uk_ledger_trade_type    UNIQUE (trade_id, entry_type),
    CONSTRAINT fk_ledger_wallet        FOREIGN KEY (wallet_id) REFERENCES wallet (wallet_id)
                                       ON UPDATE RESTRICT ON DELETE RESTRICT,
    CONSTRAINT fk_ledger_trade         FOREIGN KEY (trade_id)  REFERENCES trade (trade_id)
                                       ON UPDATE RESTRICT ON DELETE RESTRICT,
    CONSTRAINT ck_ledger_amount        CHECK (amount > 0),
    INDEX ix_ledger_wallet_time        (wallet_id, recorded_at)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- SHIPMENT: delivery of (part of) a trade's quantity (FR-9)
-- Sum of shipment quantities per trade <= trade.quantity_kg is enforced
-- by Hassan's inventory/logistics routines.
-- ---------------------------------------------------------------------
CREATE TABLE shipment (
    shipment_id  INT UNSIGNED NOT NULL AUTO_INCREMENT,
    trade_id     INT UNSIGNED NOT NULL,
    quantity_kg  INT UNSIGNED NOT NULL,
    status       ENUM('PENDING','DISPATCHED','IN_TRANSIT','DELIVERED','CANCELLED')
                              NOT NULL DEFAULT 'PENDING',
    CONSTRAINT pk_shipment          PRIMARY KEY (shipment_id),
    CONSTRAINT fk_shipment_trade    FOREIGN KEY (trade_id) REFERENCES trade (trade_id)
                                    ON UPDATE RESTRICT ON DELETE RESTRICT,
    CONSTRAINT ck_shipment_quantity CHECK (quantity_kg > 0),
    INDEX ix_shipment_trade         (trade_id)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- SHIPMENT_EVENT: time-ordered dispatch/delivery history (FR-9)
-- ---------------------------------------------------------------------
CREATE TABLE shipment_event (
    event_id     BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    shipment_id  INT UNSIGNED    NOT NULL,
    event_type   ENUM('CREATED','DISPATCHED','IN_TRANSIT','DELIVERED','CANCELLED') NOT NULL,
    occurred_at  DATETIME(6)     NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    details      VARCHAR(255)    NULL,
    CONSTRAINT pk_shipment_event    PRIMARY KEY (event_id),
    CONSTRAINT fk_event_shipment    FOREIGN KEY (shipment_id) REFERENCES shipment (shipment_id)
                                    ON UPDATE RESTRICT ON DELETE RESTRICT,
    INDEX ix_event_shipment_time    (shipment_id, occurred_at)
) ENGINE=InnoDB;
