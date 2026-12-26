# Finance
Owner: Jyotish Kumar

Load after the schema:
```bash
mysql -u root -p ipe < sql/finance/01_wallet_ledger.sql
mysql -u root -p ipe < sql/finance/02_views.sql
```

## How the money works
Each wallet has two parts:
- **available**: money the trader can still use;
- **reserved**: money locked for buy orders that haven't been filled yet.

1. **Place a BUY order**: the money for it moves from available to reserved (`reserve_funds`). If there isn't enough, it fails.
2. **Cancel a BUY order**: the reserved money goes back to available (`release_funds`).
3. **A trade happens** (`settle_trade_money`): the buyer's reserved money is used, the buyer gets back any difference if the trade price was lower than their bid, the seller is paid, and two ledger rows are written: a DEBIT for the buyer and a CREDIT for the seller.

Example: Bistro bids Rs 85/kg for 200 kg, so 17,000 is reserved. The trade happens at Rs 80/kg. Bistro pays 16,000, gets 1,000 back, and the farmer receives 16,000.

## Procedures, triggers, view
| Name | Type | Purpose |
| --- | --- | --- |
| `register_trader` | procedure | Creates a trader and their wallet together |
| `reserve_funds` | procedure | Locks money for a buy order |
| `release_funds` | procedure | Unlocks money when an order is cancelled |
| `settle_trade_money` | procedure | Moves money from buyer to seller for a trade |
| `ledger_no_update`, `ledger_no_delete` | triggers | The ledger can't be edited or deleted |
| `wallet_summary` | view | Each wallet's money, checked against its ledger |

**Errors:** every procedure stops with an error (`SIGNAL`) instead of doing something wrong. The messages are:
- `Starting money cannot be negative` (register_trader)
- `Amount must be more than zero`, `Trader has no wallet` (reserve_funds, release_funds)
- `Not enough money in wallet` (reserve_funds), `Cannot release more than is reserved` (release_funds)
- `Trade not found, or buyer or seller has no wallet`, `Trade money already settled`, `Buyer does not have enough reserved money` (settle_trade_money)

**Transactions:** these procedures don't COMMIT themselves. The caller (Ali's order code or Kareem's settlement) starts the transaction, calls them, and does COMMIT, or ROLLBACK if anything fails. That way the trade, the stock and the money all succeed or fail together.

**Locking:** `SELECT ... FOR UPDATE` locks the wallet row. If two orders try to use the same money at the same time, the second one waits for the first to finish, then sees the updated balance.

## Queries (`03_financial_queries.sql`)
1. All wallets, richest first
2. One trader's ledger history
3. Money earned vs spent per trader
4. Kg traded, value and average price per variety
5. Traders who spent over Rs 20,000 (HAVING)
6. Check that every trade's debit equals its credit
7. Check that every wallet matches its ledger
8. EXPLAIN showing the ledger index is used (`key = idx_ledger_wallet`)

## Tests
See `tests/finance/`.
