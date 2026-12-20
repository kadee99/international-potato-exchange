# Finance
Owner: Jyotish Kumar. Wallets, fund reservations, ledger postings, financial queries and integrity tests.

## Files
| File | Purpose |
| --- | --- |
| `01_wallet_ledger.sql` | Stored procedures, functions and triggers |
| `02_views.sql` | Reconciliation and settlement views |
| `03_financial_queries.sql` | Eight reporting/audit queries and EXPLAIN checks |
| `../../tests/finance/` | Integrity tests and a concurrency test |

## Money model
```
wallet total           = available_balance + reserved_balance
buy order reservation  = remaining_kg × limit_price
trade amount           = quantity_kg × execution_price
ledger check           = total == opening_balance + Σ credits − Σ debits
```
Reserving and releasing funds only move money between `available` and `reserved`, so the total never changes. Only settlement changes totals, and it always posts one DEBIT (buyer) and one CREDIT (seller) of the same amount. As a result, the sum of all wallet totals always equals the sum of opening balances.

## Interface for other modules
None of these routines commits or rolls back. Call them inside your own transaction, and roll back if any of them raises an error. Business-rule errors use SQLSTATE `45000`, and their messages start with `IPE-FIN:`.

| Routine | Who calls it | What it does |
| --- | --- | --- |
| `sp_register_trader(name, contact, role, opening, OUT trader_id, OUT wallet_id)` | Bilal (trader CRUD) | Inserts the trader and opens their wallet |
| `sp_open_wallet(trader_id, opening, OUT wallet_id)` | Bilal, if traders are inserted separately | Opens the single PKR wallet; rejects a second wallet |
| `sp_reserve_funds(trader_id, amount)` | Ali (place BUY) | Locks the wallet and moves `amount` to reserved; rejects if available funds are too low |
| `sp_release_funds(trader_id, amount)` | Ali (cancel / expire BUY) | Locks the wallet and returns `amount` to available; rejects more than is reserved |
| `sp_settle_trade_funds(trade_id)` | Kareem (settlement) | Validates the trade and moves the money; posts DEBIT + CREDIT |
| `fn_trade_amount(kg, price)` | Anyone | `ROUND(kg × price, 2)` |
| `fn_wallet_ledger_balance(wallet_id)` | Reports / tests | opening + credits − debits |

### Placing and cancelling a BUY order (Ali)
```sql
START TRANSACTION;
INSERT INTO market_order (trader_id, variety_id, side, limit_price, original_kg, remaining_kg)
VALUES (?, ?, 'BUY', ?, ?, ?);
CALL sp_reserve_funds(?, fn_trade_amount(?, ?));   -- kg, limit_price
COMMIT;                                            -- ROLLBACK on any error

-- cancel/expire: release only the unfilled part
CALL sp_release_funds(trader_id, fn_trade_amount(remaining_kg, limit_price));
```

### Settling a trade (Kareem)
```sql
START TRANSACTION;
-- lock orders / lots (Ali, Hassan) ...
INSERT INTO trade (buy_order_id, sell_order_id, execution_price, quantity_kg) VALUES (...);
CALL sp_settle_trade_funds(LAST_INSERT_ID());
-- update order remaining/status (Ali), move stock (Hassan) ...
COMMIT;            -- or ROLLBACK if anything signalled
```
For a fill of `q` kg at price `p` against a buy limit `L`, `sp_settle_trade_funds`:
- removes `q × L` from the buyer's reserved balance, which is exactly what that BUY order reserved for those kilograms;
- returns `q × (L − p)` to the buyer's available balance (the price-improvement refund);
- credits `q × p` to the seller's available balance;
- inserts the two ledger rows.

It rejects a trade that has already been posted, wrong order roles, different varieties, a self-trade, a price outside the limits, or a reservation too small for the fill. It locks the two wallets in ascending `wallet_id` order, so two concurrent settlements cannot deadlock on wallets.

## Triggers
| Trigger | Rule |
| --- | --- |
| `trg_ledger_entry_no_update` | Ledger rows are immutable |
| `trg_ledger_entry_no_delete` | Ledger rows cannot be deleted |
| `trg_wallet_guard_update` | A wallet cannot change owner, and its opening balance is fixed |

## Views
| View | Healthy when |
| --- | --- |
| `v_wallet_summary` | `is_reconciled = 1` for every wallet |
| `v_reservation_check` | `reservation_gap = 0` for every wallet (reserved = Σ open BUY remaining × limit) |
| `v_trade_settlement` | `is_balanced = 1` for every trade (debit = credit = qty × price, on the right wallets) |

## Financial queries (`03_financial_queries.sql`)
1. Wallet overview with reconciliation status
2. Wallet statement with running balance (window `SUM … OVER`)
3. Net cash flow per trader in a period, ranked (`RANK()`)
4. Daily turnover and VWAP per variety
5. Trade-to-trade price change (`LAG`), which shows the Great Spud Crash as −62.5%
6. Share of each trader's money locked in open buy orders (correlated subquery)
7. Largest buyer/seller pairs by value (four-way join)
8. Integrity audit (`UNION ALL` of all invariant checks). An empty result means healthy.

## Index analysis (EXPLAIN)
These were measured on the test fixtures in MySQL 8.0.

**Wallet statement** (`WHERE wallet_id = ? ORDER BY recorded_at`)
```
type=ref  key=ix_ledger_wallet_time  ref=const  Extra=NULL
```
The composite index serves both the filter and the sort, so there is no filesort. Without the index this is a full scan of `ledger_entry`, which is the largest table.

**Order book** (`WHERE variety_id=? AND side='SELL' AND status IN (...) ORDER BY limit_price, placed_at`)
```
type=range  key=ix_order_book  Extra=Using index condition; Using filesort
```
The index narrows the search to one variety and side, so the order engine never scans other varieties. A filesort remains, because `status IN (two values)` splits the index into two ranges. This is cheap, since only open orders for one variety are sorted. If it ever matters, query `status = 'OPEN'` and `'PARTIALLY_FILLED'` separately, or index an `is_active` flag.

## Tests
```bash
tests/finance/run_finance_tests.sh -u root -p
```
This drops and recreates the `ipe_finance_test` database (override with `IPE_TEST_DB`), loads schema and finance, and runs:
- **37 integrity tests** (`tests/finance/test_finance.sql`). They cover registration, reservations, full and partial fills, price-improvement refunds, double-settlement, rejected settlements rolling back atomically, wrong roles, self-trade, ledger immutability, CHECK and unique constraints, reconciliation, conservation of money, and the −62.5% crash.
- **1 concurrency test** (`tests/finance/concurrency_reserve_test.sh`). Two sessions try to reserve 60,000 each from a 100,000 wallet at the same moment. Exactly one succeeds, and the other gets `insufficient available funds`.

Last run: 37/37 + concurrency PASS on MySQL 8.0.46.
