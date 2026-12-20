# Finance tests
Owner: Jyotish Kumar.

```bash
tests/finance/run_finance_tests.sh -u root -p
```
The script **drops and recreates** `ipe_finance_test` (set `IPE_TEST_DB` to change it). It loads `sql/schema` and `sql/finance` and runs both suites. It exits non-zero if any test fails.

| File | What it checks |
| --- | --- |
| `test_finance.sql` | 37 integrity tests; prints a PASS/FAIL table and a summary |
| `concurrency_reserve_test.sh` | Two simultaneous reservations against the same wallet; exactly one may succeed |

The tests build their own fixtures, so they do not depend on seed data. Order and stock updates that belong to other modules are simulated with plain `UPDATE`s, so these tests check finance in isolation. End-to-end settlement tests belong with Kareem's module.
