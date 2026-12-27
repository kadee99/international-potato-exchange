# Seed data
Owner: Bilal Ghazi

`01_seed.sql` fills all 10 tables. Load it into an empty database after the schema and **before** `sql/inventory/inventory_logistics.sql`. The seed contains finished shipments, which the inventory triggers reject:
```bash
mysql -u root -p ipe < sql/seed/01_seed.sql
```
It runs in one transaction, so if anything fails nothing is saved. Loading it twice fails on duplicate keys. To reset, reload `sql/schema/01_schema.sql` (this **deletes all data**), then every other file in the order given in the [user guide](../../docs/user-guide.md#create-the-database).

| Table | Rows | Table | Rows |
| --- | --- | --- | --- |
| trader | 13 | market_order | 26 |
| wallet | 13 | trade | 11 |
| potato_variety | 10 | ledger_entry | 22 |
| warehouse | 10 | shipment | 12 |
| inventory_lot | 21 | shipment_event | 19 |

## What is in it
- Orders in every status: open, partly filled, filled and cancelled.
- **The Great Spud Crash** on 18 December: Russet Burbank trades at 80, a 10,000 kg offer arrives at 30, and the next trade is at 30 (down 62.5%).
- A wholesaler reselling stock they bought (trader 12), and a new farmer with no activity (trader 13).
- Trades split over two shipments, and trades not fully shipped yet.

Ledger entries and wallet balances are calculated from the orders and trades, not typed in, so they always agree. All names are made up and contacts use the reserved `.example` domain. Amounts are in the team's simulated currency.

If you change the data, run the checks in [tests/README.md](../../tests/README.md).
