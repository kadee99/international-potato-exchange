# PotatoStreet identity — The Potato Standard

Design direction: an agricultural market newspaper crossed with a professional commodity terminal. Warm paper, sharp editorial rules, ultramarine identity, acid-lime quote accents and a dark chart. Red is reserved for the executed crash and ask-side information. Green identifies bids. The irregular potato silhouette with a custom P and three eyes is a self-contained original SVG, not a third-party asset. The masthead, commodity passport, Spud Wire and the slogan “The market has eyes.” establish a consistent brand voice.

The prior harvest workstation was too muted and the initial blue dashboard too generic. A light paper terminal provides a more distinctive alternative without changing the underlying market architecture. The quote, chart, liquidity and ticket retain their existing roles. The Great Spud Crash uses an explicit three-stage sequence; the wire and last-price treatment change only when the sale executes. No external fonts, paid dependencies or copied brands.

## Verification
Run `python frontend/tests/identity_browser.py` with Python Playwright and Chromium available. Set IPE_URL for a served application or IPE_SCREENSHOTS to a screenshot output directory. The offline checks passed using the application sources inlined into Chromium: initial price, supply shock, executed crash, volume, VWAP, turnover, marker bounds, depth view, order preview, invalid quantity, reset, crash and normal wire colors, responsive widths 1024/768/390, and zero uncaught JavaScript errors. Localhost navigation was blocked by the browser environment; deployment/module-loading verification and backend integration are pending.

No database changes, real orders or modifications to other contributors' modules. The simulation has two actual fixture executions, not a fabricated candlestick history.
