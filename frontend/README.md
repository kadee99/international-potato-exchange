# Potato Street

From the repository root, run `python -m http.server 8000 --directory frontend` and visit [the desk](http://localhost:8000/prototype/). See the [demo walkthrough](prototype/README.md) for the scenario, chart and order preview.

## Session report

Open **Trade tape → Session report** to inspect all executions through the current replay step. The five-minute tape filter, illustrative offers and pre-session chart history do not change the report. The percentage compares the last execution with the first one in the session. Each bar shows a price's share of total kilograms. The five busiest price levels appear on screen. CSV includes every execution in chronological order, with source, UTC timestamp, kg and fixed two-decimal USD prices and values.

After the crash, the two executions total 700 kg and $31,000.00. That gives a volume-weighted price of $44.29/kg. An offer alone cannot change these totals.

**Exchange API** is a separate read-only view. Serve the frontend on the same origin as the [proposed endpoint](../sql/settlement/CONTRACT.md), enter a variety ID and UTC date, then select **Load trades**. A static server alone cannot provide records. The request spans midnight inclusive to the next midnight exclusive. The endpoint must return the full day's executions as an array, numeric IDs encoded as strings, trade ID as numeric sequence, UTC timestamps ending in Z, whole kg and integer USD cents. A missing, invalid or empty response produces no export. Switching sources discards pending responses. The desk itself always remains a simulation.

## Checks

Run `node --test frontend/tests/*.test.mjs`. With Python Playwright and Chromium installed, run `python frontend/tests/report_browser.py` and the other browser scripts in that directory. Set `CHROMIUM_PATH` if necessary. The report test intercepts API reads with controlled responses and checks the downloaded files. It does not certify backend integration.
