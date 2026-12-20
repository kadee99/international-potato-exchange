# Trade settlement

`01_settle_trade.sql` owns the transaction for one match. See [the integration contract](CONTRACT.md) for the helper signatures and pending dependencies. All amounts are simulated USD.

## Run the MySQL 8 checks

Use a disposable local MySQL 8 instance with InnoDB and Performance Schema enabled, the MySQL command-line client and Python 3. The test account needs permission to create and drop test databases, install routines, triggers and views, and read `performance_schema.data_locks` and `data_lock_waits`. Configure the local test login once, then run from the repository root.

```sh
mysql_config_editor set --login-path=ipe-test --host=127.0.0.1 --user=ipe_test --password
python sql/settlement/checks/run.py ../finance-checkout/sql
```

The argument points to a trusted checkout of the schema and finance SQL from `feature/schema-finance` at `f5e9606`. Omit it once those files are in this branch. The runner uses local TCP port 3306 by default. Set `IPE_PORT` for a different port or `IPE_MYSQL` for the client executable.

Each case creates a unique `ipe_test_<uuid>` database and drops it afterwards. The fixture supplies test implementations of the two pending order and inventory helpers. Never install the fixture on a shared database.

- Single-session checks cover invalid matches, partial fills, refunds, forced rollback and final settlement.
- A deliberately inconsistent transaction must produce six specific reconciliation rows and leave no exceptions after rollback.
- A controller locks the sell order and waits until MySQL reports two different buyers waiting for the same row. It then releases the lock. Two requests for 100 kg must yield one fill. Two requests for 50 kg must both succeed. Each race starts with 100 kg. The tests check returned trade IDs, order states, stock, balances, reservations and ledger entries without assuming which buyer wins.

## Reconcile a market

Install `02_reconciliation.sql` after the schema. Run `SELECT * FROM settlement_exceptions;` for a read-only report. Each exception shows the expected and actual value, with the unit in the fault name. The entity ID refers to the trader for buy reserves, lot for sell reserves, order for filled kg or trade for ledger discrepancies. A NULL ledger amount indicates a missing entry for the expected wallet.

The report assumes cancelled orders retain the unfilled quantity and release their reservations. It checks aggregate obligations across orders, including multiple orders sharing one wallet or lot. It diagnoses drift without repairing data or blocking trades.
