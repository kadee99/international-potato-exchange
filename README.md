# International Potato Exchange (IPE)
CS-220 Database Design & Implementation | BESE-16B | NUST SEECS

A simulated potato commodity market: Wall Street, but potatoes. Traders place buy and sell orders, reserve stock and simulated USD, settle trades atomically, and track shipments. No real payments.

## Stack
MySQL (InnoDB), Python Flask, HTML/CSS/JavaScript, Chart.js.

## Team
| Member | Module | Branch |
| --- | --- | --- |
| Kareem Azzam | GUI and atomic settlement | feature/trading-interface |
| Ali Rehan | Order engine and backend | feature/order-engine |
| Jyotish Kumar | Schema and finance | feature/schema-finance |
| Hassan Ghazi | Inventory and logistics | feature/inventory-logistics |
| Bilal Ghazi | Traders, sample data and testing | feature/traders-testing |

Each member owns their module's queries, tests, documentation and individual reflection. Workload target: roughly 20% each.

## Workflow
Work on your feature branch, commit your own work, open a pull request into main and request review from @kadee99. Kareem coordinates integration. Never force-push, commit credentials, or merge another member's work without agreement. Main is intended to be owner-controlled; these instructions are not technical enforcement until an active GitHub ruleset is configured.

See [module interfaces and responsibilities](docs/TEAM.md). See the [local setup](frontend/README.md) and [trading demonstration and verification queries](docs/trading-handoff.md) for the combined module workflow.
