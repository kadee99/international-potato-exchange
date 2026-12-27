# Concurrency test (two buyers, same money)

This test shows that two orders can't spend the same money at once. You need two MySQL terminals open on the test database.

Setup (either terminal):
```sql
CALL register_trader('Race Buyer', 'race@test.com', 'RESTAURANT', 100000);
SELECT trader_id FROM trader WHERE contact = 'race@test.com';   -- say it is 4
```

| Step | Terminal A | Terminal B |
| --- | --- | --- |
| 1 | `START TRANSACTION;` | |
| 2 | `CALL reserve_funds(4, 60000);` (works) | |
| 3 | | `START TRANSACTION;` |
| 4 | | `CALL reserve_funds(4, 60000);` (**waits**, because A has the wallet locked) |
| 5 | `COMMIT;` | B wakes up and gets **ERROR Not enough money in wallet** |
| 6 | | `ROLLBACK;` |

Check: `SELECT available_balance, reserved_balance FROM wallet WHERE trader_id = 4;` should show **40000 / 60000**. Only one reservation went through.

**Why:** `reserve_funds` reads the wallet with `SELECT ... FOR UPDATE`. That locks the row, so B has to wait until A finishes, and then B sees only 40,000 left.
