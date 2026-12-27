# International Potato Exchange

A simulated commodity exchange for potatoes. Traders place limit orders, reserve stock or funds and settle trades in MySQL. The market replay shows why a lower offer changes the order book before it changes the last traded price.

## Run locally

- **Connected trading desk** — Follow the [database and server setup](frontend/README.md). Run `python frontend/serve.py` and open [the desk](http://127.0.0.1:5000/). Orders change local database records. Use only on a trusted computer with simulated accounts.
- **Browser replay** — Run `python -m http.server 8000 --bind 127.0.0.1 --directory frontend` and open [the demo](http://127.0.0.1:8000/prototype/). No database is needed.

## Verification

See the [demo and verification queries](docs/trading-handoff.md), [settlement tests](sql/settlement/README.md) and [browser checks](frontend/prototype/README.md).

## Contributors

| Contributor | Module |
| --- | --- |
| Kareem Azzam | Trading interface and atomic settlement |
| Ali Rehan | Order matching and Flask API |
| Jyotish Kumar | Schema, wallets and ledger |
| Hassan Ghazi | Inventory and logistics |
| Bilal Ghazi | Traders, sample data and functional testing |
