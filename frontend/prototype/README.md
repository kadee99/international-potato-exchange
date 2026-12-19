# Potato Street / Trading desk

From the repository root run `python -m http.server 8000 --directory frontend`, then open `http://localhost:8000/prototype/`.

The three-step scenario begins with a 200 kg trade at PKR 80, adds a 10,000 kg offer at PKR 30 without changing the last executed price, and then executes 500 kg at PKR 30. Reset restores the fixture. The price trace and volume use the existing Day 1 market model. The depth view uses illustrative order-book levels; the order ticket calculates notional and previews orders only. No API, database writes, real funds, or actual order matching occur in this frontend.

Browser regression: install Python Playwright and Chromium, then run `python frontend/tests/terminal_browser.py`. Default mode serves the actual repository files and ES module imports using Playwright request routing; set `IPE_URL` to a served prototype URL to test normal module loading. Set `IPE_SCREENSHOTS` to a directory to save desktop, crash and mobile captures. Set `CHROMIUM_PATH` if needed.

## Candlestick context
The default chart aggregates explicitly synthetic pre-session executions into five-minute OHLC bars and then adds the unchanged session executions. No invented bars fill missing intervals; the history does not affect session totals or SQL. Hover or focus a candle to inspect its values; Price and Depth retain the earlier views. Run `node frontend/tests/history.test.mjs` for the aggregation checks.

## Exchange experiences
Opening bell is an optional replay; the market wire shows only events reached by the current scenario. Latest execution certificate displays the current synthetic execution from the existing market model and is explicitly marked NOT SETTLED. All dialogs support keyboard dismissal and focus restoration. No database writes or additional market state are created.

## Liquidity and order shortcuts
Depth uses a shared cumulative-quantity scale and a numeric PKR/kg price axis (not equally spaced book rows). The asks and bids use a common displayed-quantity scale. Selecting an ask loads a BUY limit; selecting a bid loads a SELL limit. Quantity stays under the trader’s control, focus moves to the limit field, and nothing is matched or submitted. Run `node --test frontend/tests/*.test.mjs` for pure market, candle and liquidity checks.
