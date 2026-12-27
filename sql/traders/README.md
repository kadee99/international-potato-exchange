# Traders
Owner: Bilal Ghazi

Load after the schema and `sql/finance/01_wallet_ledger.sql`:
```bash
mysql -u root -p ipe < sql/traders/01_trader_crud.sql
mysql -u root -p ipe < sql/traders/02_views.sql
```

## Procedures
| Call | What it does |
| --- | --- |
| `create_trader(name, contact, role, starting_money, @id)` | Checks the details, creates the trader and wallet through Jyotish's `register_trader`, returns the new ID |
| `get_trader(id)` | One trader with their wallet, or no row |
| `update_trader(id, name, contact, role)` | Changes the details, never the money |
| `delete_trader(id)` | Deletes a trader and wallet, only if they have no orders and no stock |

`check_trader_details` is a helper used by create and update.

**Transactions:** like the finance procedures, these don't COMMIT. Create and delete each change two tables, so always wrap them:
```sql
START TRANSACTION;
CALL create_trader('Spud Shack', 'hi@spudshack.example', 'RESTAURANT', 5000, @id);
COMMIT;          -- or ROLLBACK if the call failed
SELECT @id;
```

**Why delete is restricted:** orders, trades and ledger entries point to the trader. Deleting them would destroy the trading history.

## Views
| Name | Purpose |
| --- | --- |
| `trader_directory` | Each trader's money, stock and number of open orders |
| `trade_history` | Every trade with buyer, seller and variety names |
| `trader_activity` | Kg and value bought and sold per trader |

## Queries (`03_trader_queries.sql`)
1. Restaurants by name
2. Search by part of a name
3. Traders and money per role (GROUP BY)
4. Traders with no orders (NOT EXISTS)
5. Best bid and ask per variety
6. Sellers ranked by value (RANK)
7. Traders above their role's average money (correlated subquery)
8. Price change between trades (LAG), shows the crash
9. Traders who placed both buy and sell orders (HAVING)
10. EXPLAIN for a lookup by contact (`type = const`, `key = contact`)

Tests: see [tests/README.md](../../tests/README.md).
