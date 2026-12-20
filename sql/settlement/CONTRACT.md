# Atomic settlement

This branch implements the transaction owner against the schema and finance code at `feature/schema-finance` commit `f5e9606`. The order and inventory interfaces below are proposals pending team agreement. The terminal still uses simulated trades.

## Calling from the matching engine

Use a dedicated idle MySQL 8 InnoDB connection with strict SQL mode and UTC time. Submit a match only after the order placements and reservations have committed. For a 40 kg fill at $7.25/kg, use

```sql
SET @trade_id = NULL;
CALL settle_trade(2, 1, 40, 7.25, @trade_id);
SELECT @trade_id;
```

The arguments are buy order ID, sell order ID, whole kg, USD per kg and the output trade ID. Bind parameters in the backend. Validate whole kg and cents before binding to avoid numeric coercion. Only read the output after a successful call. The matcher selects a price within both limits. Self-trades are rejected.

Settlement locks both orders in ascending ID order, wallets by ascending trader ID, then the seller's lot. Use the same order for competing operations. The procedure rechecks eligibility and reservation coverage for the remaining orders under lock. Reservations are pooled by wallet and lot, so placement and cancellation must preserve the aggregate totals.

Each helper must signal on failure and leave transaction control to the caller.

| Helper | Effect |
| --- | --- |
| Ali · `apply_order_fill(order_id, kg)` | Reduce the remaining quantity and set FILLED or PARTIALLY_FILLED. No additional reservation release. |
| Hassan · `transfer_reserved_stock(lot_id, buyer_id, kg)` | Move reserved kg into buyer stock of the same variety at the same warehouse. |
| Jyotish · `settle_trade_money(trade_id)` | Consume the buyer's limit reservation for the fill, return price improvement, credit the seller and post both ledger entries. |

A database error rolls back the fill. After a deadlock, re-read eligibility before retrying the whole match. Never blindly retry an uncertain commit after losing the connection.

## Reproducible checks

Use an empty disposable database only. The schema script drops tables. Run these files in order with the MySQL client, stopping on errors.

1. `sql/schema/01_schema.sql` from f5e9606
2. `sql/finance/01_wallet_ledger.sql` from f5e9606
3. `sql/settlement/01_settle_trade.sql`
4. `sql/settlement/checks/fixture.sql` (test doubles for orders and stock)
5. `sql/settlement/checks/verify.sql`

The checks cover invalid quantities and prices, incompatible orders, short reservations, price improvement, a forced credit failure, rollback, final fill and repeat attempts. Expect two trades for 100 kg, $770 paid, $230 left in the buyer wallet and four ledger entries. Rolled back inserts may leave ID gaps.

Still required before integration: substitute the team's helpers, test two concurrent buyers competing for the last stock, and reconcile aggregate reservations across multiple open orders.

## Proposed market read API

The proposed integration point for the Flask backend is `GET /api/markets/{varietyId}/trades?from=...&to=...`. Return a JSON array of committed executions in the half-open UTC interval [from, to), sorted by execution time then trade ID. Use an empty array for no fills and a non-success response on failure. Never replace missing data with the demo fixture.

```json
[{"id":"1","sequence":1,"varietyId":"1","executedAt":"2026-12-20T09:00:00Z","priceMinor":725,"quantityKg":40}]
```

Map trade_id to a string ID and numeric sequence, the buy order's variety_id to a string, and execution_price to integer USD cents using decimal arithmetic. Pass the same variety ID to marketSnapshot. Resting offers belong in a separate book response.
