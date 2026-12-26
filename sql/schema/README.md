# Schema
Owner: Jyotish Kumar

`01_schema.sql` creates all 10 tables. Run it first:
```bash
mysql -u root -p -e "CREATE DATABASE ipe"
mysql -u root -p ipe < sql/schema/01_schema.sql
```

## Tables
| Table | What it stores | Keys |
| --- | --- | --- |
| trader | Farmers, restaurants, wholesalers | PK trader_id, contact is UNIQUE |
| wallet | Each trader's money (one wallet each) | PK wallet_id, FK + UNIQUE trader_id |
| potato_variety | Types of potato | PK variety_id |
| warehouse | Storage places and capacity | PK warehouse_id |
| inventory_lot | Who owns how many kg of which potato, where | PK lot_id, FKs owner_id, variety_id, warehouse_id |
| market_order | Buy and sell orders | PK order_id, FKs trader_id, variety_id, lot_id |
| trade | A match between a buy and a sell order | PK trade_id, FKs buy_order_id, sell_order_id |
| ledger_entry | Money record: one DEBIT + one CREDIT per trade | PK entry_id, FKs wallet_id, trade_id |
| shipment | Delivery of a trade's potatoes | PK shipment_id, FK trade_id |
| shipment_event | Dispatch/delivery history | PK event_id, FK shipment_id |

**Small changes from the proposal diagram:**
- `ORDER` is renamed `market_order`, because ORDER is a reserved word in SQL.
- `wallet.opening_balance` is added: the money a trader starts with. It lets us check each wallet against the ledger.

**Shipment values** (agreed with Hassan's module): shipment status is PENDING, DISPATCHED, DELIVERED or CANCELLED; event type is CREATED, DISPATCHED, IN_TRANSIT, DELIVERED or CANCELLED.

**Rules enforced with CHECK constraints:** balances (including the opening balance) can't go negative, prices and quantities must be positive, a BUY order has no lot and a SELL order must have one.

**Indexes:** order book lookups `(variety_id, side, status)`, ledger lookups by `wallet_id`, and trades by time.

## Normalization
- **1NF:** every column holds one value; there are no lists or repeating groups.
- **2NF:** every table has a single-column primary key, so nothing can depend on only part of a key.
- **3NF:** no column depends on another non-key column. For example, a trade's potato variety is not stored in `trade`, because it can be found through the order. Storing it twice could make the two copies disagree.
- **BCNF:** in every table, the only columns that determine other columns are keys (the ID, or UNIQUE columns like `contact`).

One deliberate exception: `ledger_entry.amount` could be calculated as quantity × price. We store it anyway because a ledger is a permanent money record that must show exactly what was paid, and triggers stop it from ever being changed.
