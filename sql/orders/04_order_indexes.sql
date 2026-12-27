-- International Potato Exchange (IPE) - Order Engine Indexes
-- Owner: Ali Rehan (feature/order-engine)
-- Target: MySQL 8 (InnoDB)
-- Run after sql/schema/01_schema.sql.
--
-- Why these indexes exist alongside Jyotish's idx_order_book (variety_id, side, status):
--
-- 1. idx_order_match covers the matching engine's hot query predicate and
--    price-time sort:
--      WHERE variety_id = ? AND side = ? AND status IN ('OPEN','PARTIALLY_FILLED')
--        AND limit_price <= ? (or >= ?)
--      ORDER BY limit_price ASC/DESC, placed_at ASC, order_id ASC
--    Without limit_price and placed_at in the index, MySQL performs a filesort
--    on matching candidates as order book depth grows.
--
-- 2. idx_order_trader_status speeds up GET /api/traders/{id}/orders and
--    cancellation / reservation audit queries filtered by trader_id and status.
--
-- 3. idx_trade_buy_order / idx_trade_sell_order speed up order lifecycle views
--    and GET /api/orders/{id} fill history lookups.

CREATE INDEX idx_order_match
    ON market_order (variety_id, side, status, limit_price, placed_at, order_id);

CREATE INDEX idx_order_trader_status
    ON market_order (trader_id, status, placed_at);

CREATE INDEX idx_trade_buy_order
    ON trade (buy_order_id, executed_at);

CREATE INDEX idx_trade_sell_order
    ON trade (sell_order_id, executed_at);
