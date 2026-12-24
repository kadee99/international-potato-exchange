# Team decisions

Write down any decision that affects more than one module, and who proposed it. Change an entry only after the team agrees.

## Schema and finance (Jyotish, PR for `feature/schema-finance`)

| # | Decision | Why | Affects |
| --- | --- | --- | --- |
| 1 | The order table is called `market_order` | `ORDER` is a reserved word in SQL | Ali, Kareem, Bilal |
| 2 | `wallet` has an `opening_balance` column | Lets us check every wallet against the ledger: money now = opening + credits − debits | Bilal (seed data) |
| 3 | A BUY order has `lot_id` NULL; a SELL order must name its lot (CHECK constraint) | A buyer has no stock yet; a seller sells from one lot | Ali, Hassan |
| 4 | Money is `DECIMAL(12,2)` PKR, prices `DECIMAL(10,2)` per kg, quantities whole kg (`INT`) | Exact money, as in the shared contract | Everyone |
| 5 | A BUY order reserves `kg × limit_price`; a cancel releases `remaining_kg × limit_price` | The trade price isn't known when the order is placed | Ali |
| 6 | Settlement uses the reservation at the limit price and refunds `kg × (limit − trade price)` to the buyer | The buyer never pays more than the trade price | Kareem, Ali |
| 7 | Every trade writes one DEBIT (buyer) and one CREDIT (seller) of `kg × trade price`; UNIQUE (trade_id, entry_type) | Double-entry rule from the shared contract | Kareem |
| 8 | Ledger rows can't be updated or deleted (two triggers) | The ledger is a permanent money record | Everyone |
| 9 | Finance procedures never COMMIT; the caller owns the transaction | "Module helpers must not commit independently" | Ali, Kareem, Bilal |
| 10 | Wallet rows are locked with `SELECT ... FOR UPDATE` before any balance check | Stops two orders spending the same money | Ali, Kareem |

### Procedures other modules call
| Procedure | Caller |
| --- | --- |
| `register_trader(name, contact, role, starting_money)` | Bilal (trader CRUD, seed) |
| `reserve_funds(trader_id, amount)` | Ali (place BUY) |
| `release_funds(trader_id, amount)` | Ali (cancel BUY) |
| `settle_trade_money(trade_id)` | Kareem (settlement, after inserting the trade row) |

### Still to agree
- Which price a match uses (the resting order's price is suggested): Ali.
- Final shipment status values: Hassan. The current ones are placeholders.
- Whether finance tests stay in `tests/finance/` or move into Bilal's shared test layout: Bilal.
