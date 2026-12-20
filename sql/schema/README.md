# Schema
Owner: Jyotish Kumar. DDL, keys, constraints and normalization for the whole database.

## Files
| File | Purpose |
| --- | --- |
| `01_schema.sql` | Creates all ten tables (drops them first). Load this before any other module. |

## Load order
```bash
mysql -u root -p -e "CREATE DATABASE ipe"
mysql -u root -p ipe < sql/schema/01_schema.sql
mysql -u root -p ipe < sql/finance/01_wallet_ledger.sql
mysql -u root -p ipe < sql/finance/02_views.sql
# then inventory, orders, settlement, traders, seed
```
Requires MySQL 8.0.16 or newer, because older versions parse `CHECK` constraints and then ignore them. If binary logging is on and you are not root, creating the functions may need `SET GLOBAL log_bin_trust_function_creators = 1;`.

## Conventions (shared contract)
- InnoDB everywhere, so foreign keys, row locks and transactions work.
- Quantities are whole kilograms: `INT UNSIGNED`.
- Prices are PKR per kg: `DECIMAL(10,2)`. Wallet and ledger amounts are PKR: `DECIMAL(14,2)`. No `FLOAT`.
- Timestamps are `DATETIME(6)` (microseconds), so orders placed in the same second still have a strict time order for matching.
- `ORDER` is a reserved word, so the table is called `market_order`.
- All foreign keys are `ON DELETE RESTRICT`. Trading history is never cascade-deleted.

## Final ERD

```mermaid
erDiagram
    TRADER ||--|| WALLET : holds
    TRADER ||--o{ INVENTORY_LOT : owns
    TRADER ||--o{ MARKET_ORDER : places
    WAREHOUSE ||--o{ INVENTORY_LOT : stores
    POTATO_VARIETY ||--o{ INVENTORY_LOT : classifies
    POTATO_VARIETY ||--o{ MARKET_ORDER : "is on"
    INVENTORY_LOT |o--o{ MARKET_ORDER : backs
    MARKET_ORDER ||--o{ TRADE : "buy side"
    MARKET_ORDER ||--o{ TRADE : "sell side"
    TRADE ||--|{ LEDGER_ENTRY : posts
    WALLET ||--o{ LEDGER_ENTRY : records
    TRADE ||--o{ SHIPMENT : permits
    SHIPMENT ||--o{ SHIPMENT_EVENT : logs

    TRADER {
        int trader_id PK
        varchar name
        varchar contact UK
        enum role "FARMER | RESTAURANT | WHOLESALER"
        datetime created_at
    }
    WALLET {
        int wallet_id PK
        int trader_id FK,UK
        decimal opening_balance
        decimal available_balance
        decimal reserved_balance
    }
    POTATO_VARIETY {
        int variety_id PK
        varchar name UK
        varchar quality_specification
    }
    WAREHOUSE {
        int warehouse_id PK
        varchar name UK
        varchar location
        int capacity_kg
    }
    INVENTORY_LOT {
        int lot_id PK
        int owner_id FK
        int variety_id FK
        int warehouse_id FK
        int available_kg
        int reserved_kg
    }
    MARKET_ORDER {
        int order_id PK
        int trader_id FK
        int variety_id FK
        int lot_id FK "NULL for BUY"
        enum side "BUY | SELL"
        enum status
        decimal limit_price
        int original_kg
        int remaining_kg
        datetime placed_at
        datetime expires_at "nullable"
    }
    TRADE {
        int trade_id PK
        int buy_order_id FK
        int sell_order_id FK
        decimal execution_price
        int quantity_kg
        datetime executed_at
    }
    LEDGER_ENTRY {
        bigint entry_id PK
        int wallet_id FK
        int trade_id FK
        enum entry_type "DEBIT | CREDIT"
        decimal amount
        datetime recorded_at
    }
    SHIPMENT {
        int shipment_id PK
        int trade_id FK
        int quantity_kg
        enum status
    }
    SHIPMENT_EVENT {
        bigint event_id PK
        int shipment_id FK
        enum event_type
        datetime occurred_at
        varchar details
    }
```

Changes from the Phase 1 proposal diagram (please confirm, see the last section):
1. `wallet.opening_balance` was added. It holds the simulated allocation given at registration. Without it the ledger cannot be reconciled, because the ledger records trade settlements only. With it, `available + reserved = opening + credits − debits` can be checked for every wallet.
2. `market_order.expires_at` (nullable) was added, so requirement 6 ("release reservations when an order expires") has something to test against.
3. `trader.created_at` was added, and `contact` is now unique, so the same person cannot register twice.
4. ORDER became `market_order`, because `ORDER` is a reserved word in SQL.

## Keys and constraints
| Table | Primary key | Unique keys | Foreign keys | CHECKs |
| --- | --- | --- | --- | --- |
| trader | trader_id | contact | – | name not blank |
| wallet | wallet_id | trader_id (1:1) | trader_id → trader | opening, available, reserved ≥ 0 |
| potato_variety | variety_id | name | – | – |
| warehouse | warehouse_id | name | – | capacity_kg > 0 |
| inventory_lot | lot_id | – | owner_id → trader, variety_id → potato_variety, warehouse_id → warehouse | unsigned kg (≥ 0) |
| market_order | order_id | – | trader_id → trader, variety_id → potato_variety, lot_id → inventory_lot | limit_price > 0; original_kg > 0; remaining_kg ≤ original_kg; BUY ⇔ lot_id NULL, SELL ⇔ lot_id NOT NULL; FILLED ⇔ remaining_kg = 0; expires_at > placed_at |
| trade | trade_id | – | buy_order_id, sell_order_id → market_order | buy ≠ sell order; price > 0; quantity > 0 |
| ledger_entry | entry_id | (trade_id, entry_type) | wallet_id → wallet, trade_id → trade | amount > 0 |
| shipment | shipment_id | – | trade_id → trade | quantity_kg > 0 |
| shipment_event | event_id | – | shipment_id → shipment | – |

`UNIQUE (trade_id, entry_type)` means a trade can never have two debits or two credits. Combined with the settlement procedure, every trade has exactly one of each.

Some rules involve more than one row or table, so a column CHECK cannot enforce them. These are enforced in procedures or triggers by the owning module:

| Rule | Enforced by |
| --- | --- |
| A sell order's lot belongs to the seller and has the same variety | Order placement (Ali) and settlement (Kareem) |
| Trade roles are BUY/SELL, same variety, price within both limits, no self-trade | `sp_settle_trade_funds` (finance) |
| Reserved funds cover the fill | `sp_settle_trade_funds` (finance) |
| Ledger is append-only | `trg_ledger_entry_no_update`, `trg_ledger_entry_no_delete` (finance) |
| Warehouse capacity is not exceeded | Capacity trigger (Hassan) |
| Total shipped quantity ≤ trade quantity | Shipment routine (Hassan) |

## Indexes
InnoDB automatically indexes primary keys, unique keys and foreign keys (unless a composite index already starts with the column). Extra indexes:

| Index | Used by |
| --- | --- |
| `market_order (variety_id, side, status, limit_price, placed_at)` | Order matching: best price first, then oldest, for one variety and side |
| `market_order (trader_id, status)` | "My open orders" and the reservation check |
| `trade (executed_at)` | Price history and daily turnover |
| `ledger_entry (wallet_id, recorded_at)` | Wallet statements |
| `inventory_lot (owner_id, variety_id)` | Finding a seller's lot of a variety |
| `shipment_event (shipment_id, occurred_at)` | Time-ordered delivery history |

The EXPLAIN output for these is in `sql/finance/README.md`.

## Normalization (3NF / BCNF)
For each relation, the non-trivial functional dependencies (FDs) are listed with their determinants. A relation is in BCNF when every determinant is a candidate key.

| Relation | Candidate keys | Non-trivial FDs | Highest NF |
| --- | --- | --- | --- |
| trader | {trader_id}, {contact} | trader_id → name, contact, role, created_at; contact → trader_id, … | BCNF |
| wallet | {wallet_id}, {trader_id} | wallet_id → all; trader_id → all | BCNF |
| potato_variety | {variety_id}, {name} | variety_id → name, quality_specification; name → variety_id, … | BCNF |
| warehouse | {warehouse_id}, {name} | warehouse_id → name, location, capacity_kg; name → … | BCNF |
| inventory_lot | {lot_id} | lot_id → owner_id, variety_id, warehouse_id, available_kg, reserved_kg | BCNF |
| market_order | {order_id} | order_id → all other attributes | BCNF |
| trade | {trade_id} | trade_id → buy_order_id, sell_order_id, execution_price, quantity_kg, executed_at | BCNF* |
| ledger_entry | {entry_id}, {trade_id, entry_type} | entry_id → all; (trade_id, entry_type) → entry_id, wallet_id, amount, recorded_at | 1NF strictly, see note** |
| shipment | {shipment_id} | shipment_id → trade_id, quantity_kg, status | BCNF |
| shipment_event | {event_id} | event_id → shipment_id, event_type, occurred_at, details | BCNF |

All attributes are atomic (1NF). Every table except `ledger_entry` has either one single-column key or only single-column candidate keys, so no partial dependencies are possible (2NF). No non-key attribute determines another non-key attribute (3NF). Every determinant is a superkey (BCNF).

\* **Trade has no variety column, by design.** A trade's variety is `market_order.variety_id` of either order. Storing it again in `trade` would create a transitive dependency (trade_id → buy_order_id → variety_id) and a chance for the two to disagree.

\*\* **Ledger amount is a deliberate, controlled redundancy.** Within `ledger_entry`, `trade_id → amount` holds, because both legs of a trade carry the same amount. That is a partial dependency on the candidate key (trade_id, entry_type), so strictly the relation is only 1NF. The amount can also be derived as `trade.quantity_kg × trade.execution_price`. We keep it anyway, for three reasons:
- A ledger is an accounting record. It must state the money that moved, and it must not depend on reading other tables correctly later.
- The rows are append-only (triggers block UPDATE/DELETE), so the update anomalies that normalization protects against cannot happen.
- Consistency is checked, not assumed: `v_trade_settlement.is_balanced` verifies debit = credit = quantity × price for every trade, and the test suite asserts it.

The fully normalised alternative is to split out `trade_posting(trade_id, amount)` and keep `ledger_entry(entry_id, trade_id, entry_type, wallet_id, recorded_at)`. We rejected it because it adds a join to every statement for no integrity gain.

**Stored balances** (`wallet.available_balance/reserved_balance`, `inventory_lot.available_kg/reserved_kg`, `market_order.remaining_kg`) are derived values too. The approved proposal chose to store them, so locking a single row is enough to check funds or stock. They are kept correct by doing every change inside a transaction, and the reconciliation views verify them.

## Decisions to confirm with the team
- **Opening balance column** and **`expires_at` column** (see above).
- **Shipment status / event types** are placeholders: `PENDING, DISPATCHED, IN_TRANSIT, DELIVERED, CANCELLED`. Hassan, change them freely, but tell finance if a shipment state should affect money (it currently does not).
- **Self-trading is rejected** at settlement. The order engine should avoid matching a trader against themselves.
- **Execution price** must be between the sell limit and the buy limit. Which price inside that range is used (e.g. the resting order's price) is the order engine's rule, as TEAM.md says.
- **Nothing in schema/finance commits.** Callers own the transaction.
