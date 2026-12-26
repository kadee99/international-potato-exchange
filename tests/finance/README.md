# Finance tests
Owner: Jyotish Kumar

```bash
mysql -u root -p -e "DROP DATABASE IF EXISTS ipe_test; CREATE DATABASE ipe_test"
mysql -u root -p ipe_test < sql/schema/01_schema.sql
mysql -u root -p ipe_test < sql/finance/01_wallet_ledger.sql
mysql -u root -p ipe_test < sql/finance/02_views.sql
mysql -u root -p --force ipe_test < tests/finance/test_finance.sql
```
- `test_finance.sql` has 18 tests. Each one has an "Expected:" comment; compare it with the output. Some tests are meant to show an ERROR, and `--force` keeps the script running after them.
- `concurrency_test.md` is a two-terminal test showing that two buyers can't spend the same money at once.
