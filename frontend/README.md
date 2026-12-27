# Potato Street

## MySQL desk

Run locally with synthetic classroom accounts only. The account selector is not authentication. Confirming an order or cancellation changes the selected MySQL database. The demo replay remains separate. All amounts are interpreted as simulated USD without currency conversion.

Until the branches are merged, assemble a **new detached worktree** from the repository root. Use a new path for each run.

```sh
git fetch origin
git worktree add --detach ../ipe-desk origin/feature/trading-interface
cd ../ipe-desk
git restore --source=84c8104 -- sql/schema sql/finance
git restore --source=395f892 -- sql/traders sql/seed
git restore --source=7abd903 -- sql/inventory
git restore --source=676ea4b -- backend sql/orders
python -m pip install -r backend/requirements.txt
```

Use the MySQL 8 client from the worktree root. Create a fresh, empty test database first. **Stop if it already exists.** The schema drops tables. Load the historical seed before installing shipment triggers because historical rows already include final statuses.

```sql
CREATE DATABASE ipe_test_desk;
USE ipe_test_desk;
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
SELECT * FROM settlement_exceptions;
```

Expect no exceptions. Set DB_HOST=127.0.0.1, DB_PORT, DB_USER, DB_PASSWORD and DB_NAME=ipe_test_desk in your environment or a private backend/.env based on backend/.env.example. Keep credentials out of version control. Run `python frontend/serve.py` and open [the local exchange](http://127.0.0.1:5000/). The launcher serves Ali's Flask app and adds a read-only warehouse lot selector. Refresh reads current records. The chart shows the latest UTC day with executions. The book shows up to eight levels on each side.

For a repeatable check, install Python Playwright and Chromium and run `python frontend/tests/exchange_browser.py` **instead of starting the server**, against a disposable fresh seed. This test writes orders and leaves them in the selected test database. It buys 10 kg of Russet for $300, checks both ledger entries and the stock transfer, opens and cancels a sell order, cancels the residual 10 kg of a partially filled 310 kg sale, checks an insufficient-funds rejection, verifies reconciliation and loads the Dec 18 session report. If a submission fails, check order history before resubmitting because placement and matching use separate transactions.

## Static replay

From the repository root, run `python -m http.server 8000 --directory frontend` and visit [the desk](http://localhost:8000/prototype/). See the [demo walkthrough](prototype/README.md) for the scenario, chart and order preview.

## Session report

Open **Trade tape → Session report** to inspect all executions through the current replay step. The five-minute tape filter, illustrative offers and pre-session chart history do not change the report. The percentage compares the last execution with the first one in the session. Each bar shows a price's share of total kilograms. The five busiest price levels appear on screen. CSV includes every execution in chronological order, with source, UTC timestamp, kg and fixed two-decimal USD prices and values.

After the crash, the two executions total 700 kg and $31,000.00. That gives a volume-weighted price of $44.29/kg. An offer alone cannot change these totals.

**Exchange API** is a separate read-only view. Serve the frontend on the same origin as the [Flask endpoint](../sql/settlement/CONTRACT.md), enter a variety ID and UTC date, then select **Load trades**. A static server alone cannot provide records. The request spans midnight inclusive to the next midnight exclusive. The endpoint must return the full day's executions as an array, numeric IDs encoded as strings, trade ID as numeric sequence, UTC timestamps ending in Z, whole kg and integer USD cents. A missing, invalid or empty response produces no export. Switching sources discards pending responses. The replay always uses its own fixture.

## Checks

Run `node --test frontend/tests/*.test.mjs`. With Python Playwright and Chromium installed, run `python frontend/tests/report_browser.py` and the other browser scripts in that directory. Set `CHROMIUM_PATH` if necessary. The report test intercepts API reads with controlled responses and checks the downloaded files. It does not certify backend integration.
