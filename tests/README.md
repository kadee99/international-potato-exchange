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
Last run on MySQL 8.0.46 with `feature/schema-finance` at `f5e9606`: **42 of 42 passed**.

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

## Other modules
| Module | Status |
| --- | --- |
| Finance | `tests/finance/` on `feature/schema-finance` |
| Settlement and GUI | `sql/settlement/checks/` and `frontend/tests/` on `feature/trading-interface` |
| Orders and backend | Waiting for the module |
| Inventory and logistics | Waiting for the module |
| Full journey (place order, match, settle, ship) | Waiting for orders and inventory |
