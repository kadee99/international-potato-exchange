# Team agreement and module boundaries

## Kareem — GUI and settlement
Own frontend/ and sql/settlement/. Dashboard, charts, market crash demo, atomic trade settlement, locking and rollback. Settlement coordinates Ali's order updates, Hassan's stock transfer and Jyotish's wallet/ledger logic inside one transaction. Test successful trades, partial fills, competing buyers and forced failures.

## Ali — Orders and backend
Own backend/ and sql/orders/. Place, match and cancel orders, support partial fills, coordinate reservation release, expose Flask endpoints for GUI. Order matching uses compatible prices and quantities for the same variety. Agree a deterministic execution rule with the team before implementing.

## Jyotish — Schema and finance
Own sql/schema/ and sql/finance/. Finalize ERD, keys, DDL and 3NF/BCNF analysis; wallet reservation and ledger operations, financial queries and integrity tests. Publish schema early for teammates.

## Hassan — Inventory and logistics
Own sql/inventory/. Warehouses, lots, stock reservations and ownership transfers, capacity validation trigger, multiple shipments per trade and delivery history. Test capacity and shipment totals.

## Bilal — Traders, data and tests
Own sql/traders/, sql/seed/, tests/ and docs/user-guide.md (coordinate shared test files). Trader CRUD, seed at least 10 meaningful rows per table, basic queries, functional checks and user guide.

## Shared contracts
- MySQL InnoDB; whole kilograms; fixed-precision PKR.
- Trader, Wallet, Potato Variety, Warehouse, Inventory Lot, Market Order, Trade, Ledger Entry, Shipment, Shipment Event.
- Stored available/reserved balances and stock, as in the approved simpler proposal.
- A completed trade has a buyer debit and seller credit of the same amount; all updates commit or roll back together. Module helpers must not commit independently inside settlement.
- Multiple shipments allowed; total shipment quantity cannot exceed trade quantity.
- At least 10 complex queries, 2 triggers, 2 stored procedures/functions, indexing and EXPLAIN analysis, transaction tests and individual reflections.
- Use synthetic data, no real money. Agree table and API signatures before cross-module work. Record decisions in docs/ and review PRs before integration.
