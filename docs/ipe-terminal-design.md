# Potato Street design and QA

## Alternatives studied
- Floor terminal: near-black / amber, monospaced grids and dense quotes. Authentic but visually austere and easy to mistake for a terminal clone.
- Agricultural bulletin: cream paper, green ink, serif headlines and commodity tables. Memorable and domain-specific, but weaker for active order entry.
- Harvest workstation (selected): charcoal/olive surfaces, harvest gold accents, cream ink, thin rules, a custom potato/exchange mark and restrained serif editorial moments. Dense market workspace with a scenario rail, central chart/tape and order book/ticket. The humor is in the fictional commodity and wire, not decoration.

References: TradingView Supercharts (chart hierarchy and watchlist conventions), Kraken Pro trading interface (order book, ticket, depth and trade history), CME Group agricultural market reporting (units and volume discipline). No copied brand assets. URLs:
- https://www.tradingview.com/support/solutions/43000746464-getting-started-with-supercharts/
- https://support.kraken.com/articles/kraken-pro-trading-interface-guide
- https://www.cmegroup.com/trading/about-quotes.html

## System
Color: #141612 base, #1b1e19 panel, #383b31 rule, #eee9da ink, #a7ac9b secondary, #e0bc76 gold, #9bc99d bid, #f19a83 ask. System sans for UI, monospace for data, Georgia for the feature headline. 4–8px micro-spacing, 12–24px section spacing. Sharp 2px controls, no gradients or floating cards. Motion: brief execution highlight and depth-bar transitions with reduced-motion override. Responsive rail and ticket stacking; keyboard focus visible. Local SVG, no runtime external libraries.

## Scope and verification
Existing market calculation module and database design unchanged. Price trace uses only actual fixture executions, not fabricated candles. Book snapshots and depth are illustrative, not the backend matching engine; depth horizontal axis is book level, not price. Order preview is not execution. No live wallet or inventory integration. Browser checks exercise the two-stage shock, price/volume/VWAP, chart coordinates, order notional and validation, depth toggle, reset, mobile overflow and uncaught JS errors. Initial visual review found a price scaling defect; added a failing marker-bounds regression and corrected the scale. Offline browser bundling verified rendering; normal HTTP module-loading smoke test remains pending due to environment restriction. No independent design reviewer.
