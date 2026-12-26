# Trading interface and settlement • Kareem Azzam

## Two-minute demonstration

Start with a fresh copy of the [combined test database](../frontend/README.md). The MySQL desk writes to this database. Use the replay for a repeatable classroom demonstration without writes.

1. Open **Demo replay**. The first 200 kg sells at $80/kg. Release the 10,000 kg offer. The book changes, but the last trade stays at $80. Execute 500 kg at $30. The last price falls 62.5%.
2. Open **Session report**. The two fills produced $31,000 in turnover on 700 kg. Dividing the total value by the total weight gives $44.29/kg. The 9,500 kg still offered contributes nothing to that calculation.
3. Open **MySQL desk**. With Rana Farms and Russet Burbank selected, click the $30 ask, review 10 kg and confirm. Available cash falls from $56,000 to $55,700. The buyer receives 10 kg and the ledger records a $300 debit and a matching credit.
4. Click the $29 bid. Set the sell quantity to 310 kg and choose lot 1. Confirm. Only 300 kg can match. Cancel the remaining 10 kg. The $8,700 sale stands, leaving $64,400 available.
5. Check the database. The latest two trades should each show equal debits and credits. The exception report should return no rows.

```sql
SELECT t.trade_id, t.quantity_kg, t.execution_price,
       SUM(CASE WHEN e.entry_type = 'DEBIT' THEN e.amount ELSE 0 END) AS debit,
       SUM(CASE WHEN e.entry_type = 'CREDIT' THEN e.amount ELSE 0 END) AS credit
FROM trade AS t LEFT JOIN ledger_entry AS e ON e.trade_id = t.trade_id
GROUP BY t.trade_id, t.quantity_kg, t.execution_price
ORDER BY t.trade_id DESC LIMIT 2;

SELECT * FROM settlement_exceptions;
```

## Individual reflection

The most useful design decision was separating offers from executions. The crash example made the distinction easy to see. Changing an ask moves the order book immediately, while the chart and volume change only when a trade executes.

The harder boundary was between placing an order and settling it. Placement can commit before a match fails. Retrying the whole request could create a second order, so the interface asks the trader to check order history first. Within one fill, the settlement procedure owns the transaction. If posting a credit fails, the debit, trade, order updates and stock transfer all have to roll back together.

The race test also changed what counts as evidence. Two successful requests could simply have run one after another. The test now waits for MySQL to show both sessions blocked on the same sell order before releasing it. That makes the contention observable. A useful next improvement would be a unique client request ID to make recovery from an interrupted order submission safer.

## Reproduction

- [Browser test](../frontend/tests/exchange_browser.py) uses the Flask server, all four teammates' modules and a fresh test seed. It also checks cancellation before submission, a separate open sell and cancellation, insufficient funds, ledger counts, stock, layout and the historical API report for 18 December.
- [Settlement tests](../sql/settlement/README.md) run rollback, price improvement, reconciliation and competing fills in separate databases.
- [Interface contract](../sql/settlement/CONTRACT.md) identifies the procedure owners and SQL versions. The account selector is for local classroom use only. Shipment workflows are outside this test.
