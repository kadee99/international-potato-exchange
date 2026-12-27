# Tests
Each module owner adds tests for their module. Bilal coordinates the functional test record.

## Trader, seed, view and query checks
Needs a local MySQL 8 server, the `mysql` client and Python 3. The login must be allowed to create and drop databases. Save it once (same login path as the settlement checks):
```bash
mysql_config_editor set --login-path=ipe-test --host=127.0.0.1 --user=ipe_test --password
python tests/traders/run.py
```
Until the schema and finance files are merged into this branch, pass the path to a checkout of `feature/schema-finance`:
```bash
git worktree add ../ipe-schema origin/feature/schema-finance
python tests/traders/run.py ../ipe-schema/sql
```
`IPE_PORT`, `IPE_USER` and `IPE_MYSQL` override the port, user and client program. The script works in its own temporary `ipe_test_...` database and drops it at the end. It exits with an error if any check fails.

## Functional test record
Last run on 27 December 2026, MySQL 8.0.46, with `feature/schema-finance` at `84c8104`: **42 of 42 passed**.

| Area | What is checked | Checks | Result |
| --- | --- | --- | --- |
| Seed | 10+ rows in all 10 tables | 10 | Pass |
| Seed | Money, stock, fills, matching rules, capacity and shipments all agree; a deliberate error is noticed; a second load is refused | 4 | Pass |
| Views | Totals match values worked out by hand; inactive traders still appear | 5 | Pass |
| Queries | Order book, crash, reseller, trader with no orders, index use | 5 | Pass |
| Create and read | Valid trader, invalid details, duplicate contact, unknown ID, rollback | 10 | Pass |
| Update | Changed and unchanged details, unknown trader, duplicate contact | 4 | Pass |
| Delete | Blocked with orders or stock, unknown trader, clean delete | 4 | Pass |

`tests/traders/seed_checks.sql` can also be run on its own after loading the seed. It should return no rows.

## Full journey
Run on 27 December 2026 through the browser desk (scripted) and the MySQL client, with all five modules together: schema and finance `84c8104`, inventory `7abd903`, orders and backend `676ea4b`, settlement and desk `c7b0832`. Setup followed the [user guide](../docs/user-guide.md).

| Step | Expected | Result |
| --- | --- | --- |
| Load every file in the guide's order | No errors, no rows in `settlement_exceptions` | Pass |
| Add a trader in MySQL, refresh the desk | Trader appears with $5,000 | Pass |
| Buy 100 kg at $30 as that trader | `FILLED`, $2,000 left, 100 kg in the Lahore lot | Pass |
| Offer 40 kg at $35, then cancel | `OPEN`, then `CANCELLED` | Pass |
| Buy 1,000 kg at $30 | Refused: not enough money | Pass |
| Ship 60 kg of the trade | Shipment ends as `DELIVERED` | Pass |
| Ship 50 kg more | Refused: more than was traded | Pass |
| Check money and stock at the end | No exceptions, every wallet matches the ledger | Pass |
| `frontend/tests/exchange_browser.py` on a fresh seed | Pass | Pass |

## Other modules
| Module | Tests |
| --- | --- |
| Finance | `tests/finance/` on `feature/schema-finance` |
| Orders and backend | `tests/orders/` on `feature/order-engine` |
| Settlement and desk | `sql/settlement/checks/` and `frontend/tests/` on `feature/trading-interface` |
| Inventory and logistics | No test file yet. The journey above covers shipments, not warehouse capacity |
