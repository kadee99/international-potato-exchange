# Orders (`sql/orders/`)

**Owner:** Ali Rehan (`feature/order-engine`)

Deterministic price-time priority (FIFO) order engine SQL for MySQL 8 (InnoDB). All prices and notional amounts use simulated USD (`DECIMAL(10,2)` per kg, `DECIMAL(12,2)` totals).

## Files (load order)
1. `01_order_procedures.sql` — `apply_order_fill`, `place_buy_order`, `place_sell_order`, `cancel_order`, `find_compatible_matches`
2. `02_order_views.sql` — `v_open_order_book`, `v_order_book_depth`, `v_order_lifecycle`
3. `03_order_queries.sql` — 10 analytical, audit, Great Spud Crash, and `EXPLAIN` queries
4. `04_order_indexes.sql` — composite indexes for matching, trader order lookups, and trade fill lookups

## Prerequisites
Load after `sql/schema/01_schema.sql`, `sql/finance/01_wallet_ledger.sql`, and `sql/inventory/inventory_logistics.sql`. None of these procedures commit independently; callers own the transaction.

See [docs/order-engine.md](../../docs/order-engine.md) for the matching rule, state machine, lock order, and cross-module integration notes.
