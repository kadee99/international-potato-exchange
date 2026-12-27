# Order Engine & Backend API (`feature/order-engine`)

**Owner:** Ali Rehan (541279)  
**Scope:** `sql/orders/`, `backend/`, `tests/orders/`, `docs/order-engine.md`

This module implements order placement, deterministic compatible matching, partial fills, cancellation with unused-reservation release, market/order analytical SQL queries, indexing, and the Flask + MySQL 8 REST API integration.

---

## 1. Architecture & Transaction Flow

```mermaid
flowchart LR
    GUI["Trading Interface"] -->|HTTP JSON| API["Flask API (backend/ipe_backend)"]
    API -->|"1. Place BUY/SELL (Tx 1)"| ORD["place_buy_order / place_sell_order"]
    ORD --> FIN["reserve_funds (Jyotish)"]
    ORD --> INV["sp_reserve_stock (Hassan)"]
    API -->|"2. Match & Settle (Tx 2..N)"| SET["settle_trade (Kareem)"]
    SET --> FILL["apply_order_fill (Ali)"]
    SET --> TRF["sp_transfer_ownership (Hassan)"]
    SET --> LED["settle_trade_money (Jyotish)"]
    API -->|"Cancel (Tx)"| CXL["cancel_order"]
    CXL --> REL_F["release_funds (Jyotish)"]
    CXL --> REL_S["sp_release_stock (Hassan)"]
```

### Transaction Ownership Rules
- None of the SQL procedures in `sql/orders/01_order_procedures.sql` execute `COMMIT` or `ROLLBACK`.
- **Order placement** commits the order row and its wallet/stock reservation in one transaction **before** matching starts (matching `sql/settlement/CONTRACT.md`).
- **Trade matching** calls Kareem's `settle_trade(buy_id, sell_id, kg, price, @trade_id)` on a **dedicated idle MySQL connection** with `READ COMMITTED`, strict SQL mode, and UTC session time zone.
- On MySQL deadlock (`1213`) or lock wait timeout (`1205`), the backend **re-reads order and book eligibility** before retrying (bounded by `SETTLEMENT_MAX_RETRIES`).
- Lock acquisition order matches `sql/settlement/CONTRACT.md`: `market_order` (`FOR UPDATE`, ascending `order_id`) -> `wallet` (ascending `trader_id`) -> `inventory_lot`.

---

## 2. Deterministic Matching & Execution Price Rule

**Rule:** **Price-Time Priority (FIFO)** with the **resting (maker) order's limit price**.

1. **Compatibility:**
   - Opposite sides (`BUY` vs `SELL`), distinct `order_id`s
   - Same `variety_id`
   - No self-trades (`buy.trader_id <> sell.trader_id`)
   - Both orders have `status IN ('OPEN', 'PARTIALLY_FILLED')` and `remaining_kg > 0`
   - Crossing prices: `sell.limit_price <= buy.limit_price`
2. **Candidate Priority:**
   - Incoming `BUY` sorts resting `SELL` orders by: `limit_price ASC, placed_at ASC, order_id ASC`
   - Incoming `SELL` sorts resting `BUY` orders by: `limit_price DESC, placed_at ASC, order_id ASC`
3. **Execution Price:**
   - Whichever order has the earlier `(placed_at, order_id)` is the resting (maker) order, and its `limit_price` becomes `execution_price`.
   - Guaranteed invariant: `sell.limit_price <= execution_price <= buy.limit_price`.
4. **Partial Fills:**
   - Each fill executes `fill_kg = LEAST(buy.remaining_kg, sell.remaining_kg)`.
   - `apply_order_fill(order_id, kg)` decrements `remaining_kg` and sets `status = 'FILLED'` when `remaining_kg` reaches `0`, otherwise `'PARTIALLY_FILLED'`.
   - Settlement refunds `fill_kg * (buy.limit_price - execution_price)` to the buyer's available wallet balance (price improvement).

### Worked Example: The Great Spud Crash (Simulated USD)
1. Farmer places `SELL` 500 kg @ **$80.00** (reserves 500 kg stock).
2. Restaurant places `BUY` 200 kg @ **$80.00** (reserves $16,000.00). Matches resting sell @ **$80.00**. Sell becomes `PARTIALLY_FILLED` with 300 kg remaining; latest trade price = **$80.00**.
3. Another seller places `SELL` 500 kg @ **$30.00**. **Latest trade price remains $80.00** because no trade has executed yet (`GET /api/markets/{id}/summary` and `Q3` keep resting asks separate from trade history).
4. Buyer places `BUY` 500 kg @ **$30.00**. Matches resting sell @ **$30.00**. Latest trade price drops from **$80.00** to **$30.00** (`-62.50%`).

---

## 3. Order Status State Machine & Cancellation Rule

```mermaid
stateDiagram-v2
    [*] --> OPEN : place_buy_order / place_sell_order
    OPEN --> PARTIALLY_FILLED : apply_order_fill (kg < remaining_kg)
    OPEN --> FILLED : apply_order_fill (kg = remaining_kg)
    PARTIALLY_FILLED --> PARTIALLY_FILLED : apply_order_fill (kg < remaining_kg)
    PARTIALLY_FILLED --> FILLED : apply_order_fill (kg = remaining_kg)
    OPEN --> CANCELLED : cancel_order (releases full reservation)
    PARTIALLY_FILLED --> CANCELLED : cancel_order (releases remaining_kg only)
```

> **Important reconciliation convention:** When an order is cancelled, `remaining_kg` is **kept at its unfilled quantity** (not zeroed). This matches Bilal's `sql/seed/01_seed.sql` and ensures Kareem's `settlement_exceptions` check `original_kg - remaining_kg = SUM(trade.quantity_kg)` always passes. Active reservation queries always filter on `status IN ('OPEN', 'PARTIALLY_FILLED')`.

---

## 4. SQL Load Order & Deliverables

| File | Purpose |
| --- | --- |
| `sql/orders/01_order_procedures.sql` | `apply_order_fill`, `place_buy_order`, `place_sell_order`, `cancel_order`, `find_compatible_matches` |
| `sql/orders/02_order_views.sql` | `v_open_order_book`, `v_order_book_depth`, `v_order_lifecycle` |
| `sql/orders/03_order_queries.sql` | 10 queries: spread/top-of-book, compatible pairs, Great Spud Crash, partial fills, cancellations, VWAP, trader scorecard, reservation audit, `EXPLAIN` plan, cumulative depth |
| `sql/orders/04_order_indexes.sql` | Composite indexes (`idx_order_match`, `idx_order_trader_status`, `idx_trade_buy_order`, `idx_trade_sell_order`) |

Load after (matching `sql/settlement/CONTRACT.md` and `docs/user-guide.md`):
1. `sql/schema/01_schema.sql`, `sql/finance/01_wallet_ledger.sql`, and `sql/finance/02_views.sql` (Jyotish, verified at `84c8104`)
2. `sql/traders/01_trader_crud.sql`, `sql/traders/02_views.sql`, and `sql/seed/01_seed.sql` (Bilal, verified at `395f892`)
3. `sql/inventory/inventory_logistics.sql` and `sql/inventory/views.sql` (Hassan, verified at `7abd903` — load **after** `01_seed.sql`)
4. `sql/orders/01_order_procedures.sql`, `02_order_views.sql`, and `04_order_indexes.sql` (Ali)
5. `sql/settlement/01_settle_trade.sql` and `sql/settlement/02_reconciliation.sql` (Kareem, verified at `886f080`)

### Indexing & `EXPLAIN` Rationale
Jyotish's base schema defines `idx_order_book (variety_id, side, status)`. Our matching query also filters by `limit_price` and orders by `(limit_price, placed_at, order_id)`. Adding `idx_order_match (variety_id, side, status, limit_price, placed_at, order_id)` lets InnoDB perform an ordered range scan without a filesort as book depth grows. Run `Q9` in `sql/orders/03_order_queries.sql` before and after loading `04_order_indexes.sql` to compare plans.

---

## 5. Flask REST API Reference

Base URL: `http://127.0.0.1:5000/api`

| Method | Endpoint | Description |
| --- | --- | --- |
| `GET` | `/api/health` | Checks DB connectivity, UTC time zone, and installed procedures |
| `GET` | `/api/varieties` | Lists potato varieties and quality specs |
| `GET` | `/api/traders` | Lists traders and wallet balances |
| `GET` | `/api/traders/<trader_id>/orders` | Lists a trader's orders (`?status=&limit=&offset=`) |
| `GET` | `/api/orders` | Lists orders (`?variety_id=&trader_id=&side=&status=&limit=&offset=`) |
| `GET` | `/api/orders/<order_id>` | Order detail including trade fill history |
| `POST` | `/api/orders` | Places a `BUY` or `SELL` order, commits reservation, optionally auto-matches |
| `GET` | `/api/orders/<order_id>/matches` | Previews compatible resting orders without mutating DB |
| `POST` | `/api/orders/<order_id>/match` | Matches an open/partially filled order against the book via `settle_trade` |
| `POST` | `/api/orders/match-pair` | Explicitly settles `(buy_order_id, sell_order_id, quantity_kg?)` |
| `POST` | `/api/orders/<order_id>/cancel` | Cancels an order (optional `trader_id` ownership check) and releases unfilled reservation |
| `GET` | `/api/markets/<variety_id>/orderbook` | Best bid/ask, spread, open bids/asks, and aggregated price depth |
| `GET` | `/api/markets/<variety_id>/trades?from=...&to=...` | Exact contract from `sql/settlement/CONTRACT.md` (UTC half-open `[from, to)`) |
| `GET` | `/api/markets/<variety_id>/summary` | Last traded price, change %, high/low, VWAP, volume, and resting best bid/ask |

### `POST /api/orders` Example
```json
{
  "trader_id": 6,
  "variety_id": 1,
  "side": "BUY",
  "quantity_kg": 200,
  "limit_price": "85.00",
  "auto_match": true
}
```
Pass `limit_price` as a decimal USD string or integer (floats are rejected to avoid binary rounding errors). `BUY` orders must omit `lot_id` (or set it to `null`); `SELL` orders must provide `lot_id`. All prices and wallet amounts are simulated USD with no currency conversion; `priceMinor` / `price_minor` fields are exact integer USD cents.

### `GET /api/markets/<variety_id>/trades` Contract
Matches `sql/settlement/CONTRACT.md` and `frontend/js/session-report.mjs` verbatim:
```json
[
  {
    "id": "1",
    "sequence": 1,
    "varietyId": "1",
    "executedAt": "2026-12-20T09:00:00Z",
    "priceMinor": 725,
    "quantityKg": 40
  }
]
```
Returns `[]` when there are no fills in `[from, to)`, `400` on invalid parameters or `from >= to`, and `500` on database errors (never demo data).

### Error Status Codes
- `400` — validation error (bad type, non-positive kg/price, float price, invalid UTC timestamp, `BUY` with `lot_id`)
- `404` — missing order or variety
- `409` — domain conflict (insufficient funds/stock, self-trade, overfill, non-crossing prices, wrong owner, already filled/cancelled, repeated lock contention)
- `500` — unexpected database or server error

---

## 6. Cross-Module Integration Status (Verified 2026-12-27)

Status checked against the latest teammate branches (`schema-finance` `84c8104`, `traders-testing` `395f892`, `inventory-logistics` `7abd903`, `trading-interface` `886f080`):

1. **Stock transfer procedure name (Resolved):** Kareem updated `sql/settlement/01_settle_trade.sql` (`7a8633b` / `886f080`) to call Hassan's `sp_transfer_ownership(v_lot, v_buyer, p_kg, v_buyer_lot)` directly. The temporary compatibility shim has been removed from `tests/orders/test_mysql_integration.py`, which now runs against the actual team procedures with no shim.
2. **Currency convention (Confirmed — simulated USD):** All active modules connected to the trading desk interpret `DECIMAL(10,2)` prices, `DECIMAL(12,2)` wallet amounts, and integer `priceMinor` / `price_minor` fields as **simulated USD and USD cents** with no currency conversion (matching `sql/settlement/CONTRACT.md`, `frontend/README.md`, and Bilal's `docs/user-guide.md`). Note: the original Phase 1 proposal and `docs/decisions.md` #4 (`feature/schema-finance`, `84c8104`) still reference PKR/Rs.; updating that decision label is recommended during final integration so every doc matches.
3. **Seed & cancellation reconciliation (Confirmed):** Both `sql/seed/01_seed.sql` and `sql/settlement/02_reconciliation.sql` preserve `remaining_kg` on `CANCELLED` rows, and `sql/orders/01_order_procedures.sql` follows the same rule. Verified by Jyotish (`2026-12-26`), Kareem's connected desk browser test (`exchange_browser.py`), and `tests/orders/test_mysql_integration.py` (including `settlement_exceptions` returning zero rows).
4. **Shipment enums & seed load order (Resolved):** Jyotish (`84c8104`) aligned `shipment.status` (`PENDING, DISPATCHED, DELIVERED, CANCELLED`) and `shipment_event.event_type` (`CREATED, DISPATCHED, IN_TRANSIT, DELIVERED, CANCELLED`) with Hassan's triggers and added finance input validation. `sql/inventory/inventory_logistics.sql` must still be loaded **after** `sql/seed/01_seed.sql`.
5. **Column type alignment (Low risk / compatible):** `sql/schema/01_schema.sql` uses signed `INT` and `DATETIME`; `sql/inventory/inventory_logistics.sql` uses `INT UNSIGNED` parameters and `DATETIME(6)`. MySQL 8 coerces positive values cleanly, verified across all combined tests.
6. **Frontend integration note (Connected):** Kareem's `frontend/serve.py` mounts `ipe_backend.create_app()` directly and adds `GET /api/desk/lots/<owner>/<variety>`. Remember placement and matching run in separate transactions; if a match fails after placement, users should check order history before resubmitting (as documented in `docs/user-guide.md` and `docs/trading-handoff.md`).
