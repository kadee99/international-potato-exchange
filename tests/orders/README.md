# Order Engine Tests (`tests/orders/`)

**Owner:** Ali Rehan (`feature/order-engine`)

## 1. Unit tests (no DB or external packages required)
Covers input validation, exact `Decimal` parsing, price-time priority, resting-order execution price, partial fills, multi-order sweeps, self-trade exclusion, and the Great Spud Crash scenario.
```powershell
python -m unittest tests/orders/test_matching_unit.py -v
```

## 2. Flask API contract tests (uses stub service; requires Flask)
Covers HTTP status codes, JSON shapes, error mapping (`400`/`404`/`409`), cancellation ownership, and exact `GET /api/markets/{varietyId}/trades` contract matching `sql/settlement/CONTRACT.md`.
```powershell
python -m unittest tests/orders/test_api.py -v
```

## 3. MySQL 8 integration & concurrency tests (real InnoDB + `settle_trade`)
Creates a disposable database `ipe_ord_test_<uuid>`, loads the team's actual SQL modules from git branches (`schema-finance`, `inventory-logistics`, `trading-interface` calling `sp_transfer_ownership` directly, and this branch's `sql/orders/`), tests partial fill + price improvement + cancel + `settlement_exceptions` reconciliation, and runs the **Proposal Requirement 8 two-buyer concurrency test** for the last 200 kg.
```powershell
$env:IPE_TEST_DB_USER = "root"
$env:IPE_TEST_DB_PASSWORD = "your_local_password"
python -m unittest tests/orders/test_mysql_integration.py -v
```

## 4. Standalone SQL verification
Load schema, finance, inventory, and `sql/orders/01_order_procedures.sql` + `02_order_views.sql` into an empty disposable MySQL 8 database, then run `tests/orders/verify_orders.sql`.
