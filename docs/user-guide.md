# User guide
Owner: Bilal Ghazi

International Potato Exchange is a simulated potato market. No real money is involved.

**What works today:** the database, sample data, trader management and reports, all from the MySQL client. The trading desk web page is a separate demo that does not read the database yet. Placing orders, matching and shipment updates will be added here when those modules are ready.

## 1. Set up
You need MySQL 8 and this repository. Run these from the repository root, in this order:
```bash
mysql -u root -p -e "CREATE DATABASE ipe"
mysql -u root -p ipe < sql/schema/01_schema.sql
mysql -u root -p ipe < sql/finance/01_wallet_ledger.sql
mysql -u root -p ipe < sql/finance/02_views.sql
mysql -u root -p ipe < sql/traders/01_trader_crud.sql
mysql -u root -p ipe < sql/traders/02_views.sql
mysql -u root -p ipe < sql/seed/01_seed.sql
```
The schema and finance files are on `feature/schema-finance` until that branch is merged.

**Warning:** `01_schema.sql` deletes and recreates every table. Only run it again if you want to start over.

In Windows PowerShell `<` does not work. Use Command Prompt, or open `mysql -u root -p ipe` and run `source sql/schema/01_schema.sql` and so on.

Then open the database:
```bash
mysql -u root -p ipe
```

## 2. Manage traders
A trader is a `FARMER`, `RESTAURANT` or `WHOLESALER`. Each has one wallet and a unique contact.

**Add**
```sql
START TRANSACTION;
CALL create_trader('Spud Shack', 'hi@spudshack.example', 'RESTAURANT', 5000, @id);
COMMIT;
SELECT @id;
```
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

## 3. See what is happening in the market
| To see | Run |
| --- | --- |
| Everyone's money, stock and open orders | `SELECT * FROM trader_directory;` |
| All trades, with names | `SELECT * FROM trade_history ORDER BY executed_at;` |
| Who bought and sold how much | `SELECT * FROM trader_activity;` |
| Wallets checked against the ledger | `SELECT * FROM wallet_summary;` |

More examples: `sql/traders/03_trader_queries.sql` and `sql/finance/03_financial_queries.sql`.

**Available** money or stock can be used now. **Reserved** money or stock is locked for open orders.

## 4. Try the trading desk demo
On `feature/trading-interface`:
```bash
python -m http.server 8000 --directory frontend
```
Open http://localhost:8000/prototype/. It replays the potato price crash with its own sample data.

## Common errors
| Message | What to do |
| --- | --- |
| `Duplicate entry ... for key 'trader.contact'` | Another trader uses that contact. Pick a different one. |
| `Role must be FARMER, RESTAURANT or WHOLESALER` | Check the spelling of the role. |
| `Trader not found` | Check the ID in `trader_directory`. |
| `Trader has orders and cannot be deleted` | Traders with orders are kept so the history stays complete. |
| `Trader has stock and cannot be deleted` | Traders who own stock cannot be deleted. |
| `Duplicate entry '1' for key 'trader.PRIMARY'` while loading the seed | The sample data is already loaded. |
| `PROCEDURE ... does not exist` | A setup file was skipped. Run the ones after the schema again. |
