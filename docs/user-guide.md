# User guide
Owner: Bilal Ghazi

International Potato Exchange is a simulated potato market. You can add traders, buy and sell potatoes on a trading desk in the browser, and track shipments. No real money is involved. The desk shows amounts in simulated USD.

- [1. Set up](#1-set-up)
- [2. Open the trading desk](#2-open-the-trading-desk)
- [3. Trade](#3-trade)
- [4. Manage traders](#4-manage-traders)
- [5. Ship a trade](#5-ship-a-trade)
- [6. Reports](#6-reports)
- [7. Demo replay](#7-demo-replay)
- [Common problems](#common-problems)

## 1. Set up
You need MySQL 8, Python 3.10 or newer, Git and a browser.

### Get the code
Once all the pull requests are merged, clone the repository and skip to the next heading. Until then, put the modules together in a separate folder:
```bash
git fetch origin
git worktree add --detach ../ipe-desk origin/feature/trading-interface
cd ../ipe-desk
git restore --source=origin/feature/schema-finance -- sql/schema sql/finance
git restore --source=origin/feature/traders-testing -- sql/traders sql/seed tests/traders
git restore --source=origin/feature/inventory-logistics -- sql/inventory
git restore --source=origin/feature/order-engine -- backend sql/orders
```

### Create the database
From the project folder, open the MySQL client with `mysql -u root -p` and run the lines below **in this order**.

**Warning:** `01_schema.sql` deletes and recreates every table. If `CREATE DATABASE` says `ipe` already exists, stop unless you want to start over.
```sql
CREATE DATABASE ipe;
USE ipe;
SOURCE sql/schema/01_schema.sql
SOURCE sql/finance/01_wallet_ledger.sql
SOURCE sql/finance/02_views.sql
SOURCE sql/traders/01_trader_crud.sql
SOURCE sql/traders/02_views.sql
SOURCE sql/seed/01_seed.sql
SOURCE sql/inventory/inventory_logistics.sql
SOURCE sql/inventory/views.sql
SOURCE sql/orders/01_order_procedures.sql
SOURCE sql/orders/02_order_views.sql
SOURCE sql/orders/04_order_indexes.sql
SOURCE sql/settlement/01_settle_trade.sql
SOURCE sql/settlement/02_reconciliation.sql
```
The sample data must go in before the inventory file. It contains finished shipments, and the inventory triggers only accept new ones.

Then make a login for the app, with your own password:
```sql
CREATE USER 'ipe_app'@'localhost' IDENTIFIED BY 'choose_a_password';
GRANT ALL PRIVILEGES ON ipe.* TO 'ipe_app'@'localhost';
```

### Connect the app
1. Install the Python packages: `python -m pip install -r backend/requirements.txt`
2. Copy `backend/.env.example` to `backend/.env`.
3. In `backend/.env`, set `DB_PASSWORD` to the password you chose. The other values already match this guide. Never commit this file.

## 2. Open the trading desk
From the project folder:
```bash
python frontend/serve.py
```
Open http://127.0.0.1:5000/. Press Ctrl+C in the terminal to stop it.

At the top, choose a **potato variety** and who you are **trading as**. There is no login, so only run this on your own computer.

| On the desk | What it shows |
| --- | --- |
| Last execution | Price of the latest trade |
| All-time VWAP | Average price per kg, weighted by quantity |
| Order book | Open offers: **bids** are buyers, **asks** are sellers |
| Executed prices | Chart of the latest day that had trades |
| Order history | Your last 50 orders for this variety |
| Available funds | Money you can use now. Money held for open buy orders is shown as reserved |

Press **Refresh** to see changes made by others or in MySQL.

## 3. Trade
Every order has a limit: the most you will pay, or the least you will accept.

**Buy**
1. Click a price under **Asks**. This fills in a buy order at that price.
2. Set the quantity in whole kg.
3. Press **Review order**, check the details, then **Confirm**.

**Sell**
1. Click a price under **Bids**, or set **Side** to Sell and type a price.
2. Choose the **warehouse lot** to sell from. You can only sell stock you own.
3. Set the quantity, press **Review order**, then **Confirm**.

**What happens next**

| Status | Meaning |
| --- | --- |
| `FILLED` | Everything was traded |
| `PARTIALLY_FILLED` | Some was traded, the rest is waiting in the order book |
| `OPEN` | No match yet, waiting in the order book |
| `CANCELLED` | The part that was not traded has been cancelled |

When a trade goes through, the money and the potatoes change hands together. If you buy below your limit, the difference goes back to your available funds.

**Cancel:** press **Cancel** next to an open order in the history. The money or stock held for it is released. Trades that already happened stay.

**If you see an error, check the order history before trying again.** The order may have been placed even if matching failed, and sending it again would create a second one.

### Try it
With fresh sample data, choose Russet Burbank and trade as Rana Farms:
1. Click the $30.00 ask, keep 10 kg and confirm. The order is `FILLED` and available funds go from $56,000 to $55,700.
2. Set Side to Sell, enter 10 kg at $55 and confirm. Nobody is paying that much, so the order stays `OPEN`.
3. Cancel it. The 10 kg goes back to your stock.

## 4. Manage traders
Traders are managed in the MySQL client (`mysql -u ipe_app -p ipe`). Each is a `FARMER`, `RESTAURANT` or `WHOLESALER`, with one wallet and a unique contact.

**Add**
```sql
START TRANSACTION;
CALL create_trader('Spud Shack', 'hi@spudshack.example', 'RESTAURANT', 5000, @id);
COMMIT;
SELECT @id;
```
Press **Refresh** on the desk and the new trader appears under **Trading as**.

**Look up** (all traders, or one)
```sql
SELECT * FROM trader_directory;
CALL get_trader(@id);
```
**Change** (give all three details, even the ones that stay the same)
```sql
CALL update_trader(@id, 'Spud Shack Lahore', 'hi@spudshack.example', 'RESTAURANT');
```
**Delete** (only a trader with no orders and no stock)
```sql
START TRANSACTION;
CALL delete_trader(@id);
COMMIT;
```
If a call shows an error, type `ROLLBACK;` before trying again.

## 5. Ship a trade
Shipments are also handled in the MySQL client. Find the trade first:
```sql
SELECT * FROM trade_history ORDER BY trade_id DESC LIMIT 5;
```
Create a shipment with the trade ID and kg, then add events as it moves. This example ships 5 kg of trade 12:
```sql
CALL sp_create_shipment(12, 5, @shipment);
CALL sp_add_shipment_event(@shipment, 'DISPATCHED', UTC_TIMESTAMP(), 'Left Lahore Bulk Terminal');
CALL sp_add_shipment_event(@shipment, 'DELIVERED', UTC_TIMESTAMP(), 'Received');
SELECT * FROM v_shipment_latest WHERE shipment_id = @shipment;
```
- A trade can be split over several shipments, but not for more than was traded.
- Events go in order: `DISPATCHED`, then `IN_TRANSIT` as often as needed, then `DELIVERED`. Only a shipment that has not left yet can be `CANCELLED`.
- Events cannot be edited or deleted.

## 6. Reports
| To see | Run |
| --- | --- |
| Everyone's money, stock and open orders | `SELECT * FROM trader_directory;` |
| All trades, with names | `SELECT * FROM trade_history ORDER BY executed_at;` |
| Who bought and sold how much | `SELECT * FROM trader_activity;` |
| How full each warehouse is | `SELECT * FROM v_warehouse_utilization;` |
| Latest event for each shipment | `SELECT * FROM v_shipment_latest;` |
| Problems in orders, stock or money | `SELECT * FROM settlement_exceptions;` (no rows means all is well) |

For one day's trades in the browser, open **Demo replay**, then **Session report**, and choose **Exchange API**. Enter the variety ID (Russet Burbank is 1) and a date, then press **Load trades**. The sample data has the price crash on 2026-12-18. You can download the result as CSV.

## 7. Demo replay
**Demo replay** at the top of the desk plays the Great Spud Crash step by step: potatoes sell at $80, a huge offer arrives at $30, and the price falls 62.5%. It uses its own data and never changes the database.

## Common problems
| Message | What to do |
| --- | --- |
| `Database or server error` on the desk | Check that MySQL is running and that `backend/.env` is correct. Restart `serve.py` after changing it. |
| `Load traders and potato varieties first` | The database is empty. Load the sample data. |
| `Not enough money in wallet` | Lower the quantity or price, or cancel an open buy order. |
| `No stock available` | This trader has none of this variety to sell. |
| `IPE-INV: A new shipment must be PENDING` while loading the sample data | The inventory file was loaded first. Start again from `01_schema.sql` in the order above. |
| `IPE-INV: Shipments exceed traded quantity` | Ship no more than what is left of the trade. |
| `IPE-INV: Invalid event for shipment status` | Add the events in order. |
| `Duplicate entry ... for key 'trader.contact'` | Another trader uses that contact. Pick a different one. |
| `Trader has orders and cannot be deleted` | Traders with orders are kept so the history stays complete. |
| `Trader has stock and cannot be deleted` | Traders who own stock cannot be deleted. |
| `Duplicate entry '1' for key 'trader.PRIMARY'` | The sample data is already loaded. |
| `PROCEDURE ... does not exist` | A setup file was skipped. |
