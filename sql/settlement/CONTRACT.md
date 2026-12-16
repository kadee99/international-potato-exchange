# Atomic settlement — proposed integration contract

Status: draft for coordination, not an implemented SQL routine. Align names and signatures with Jyotish's final schema and Ali/Hassan's interfaces before coding.

Inputs: buy order ID, sell order ID, filled quantity and execution price (or agreed matching result). The routine is the single transaction owner; callers/helpers must not independently commit. Agree lock order globally with the finance, inventory and order modules. Use InnoDB and consistent locking reads; recheck values after obtaining locks.

1. Verify distinct order IDs, opposite sides, matching variety, distinct traders if team agrees to prohibit self-trades, compatible limits, open status and positive remaining quantity.
2. Lock affected order, wallet and lot rows in agreed deterministic order; revalidate ownership, reservations, remaining quantities and price. No external network or UI work inside the transaction.
3. Apply the agreed fill to both orders; reduce seller reserved stock and transfer the filled quantity into buyer-owned stock in the same warehouse, preserving quantity.
4. Consume buyer reservation at the buy limit for the fill, debit actual execution amount, refund excess reservation to available funds, credit seller. Add exactly one debit and one credit for the trade. Persist trade record and link required history as supported by the final schema.
5. Commit only after every step succeeds. On any error roll back all writes and surface a useful error to the caller. Agree deadlock retry behavior with Ali; retry the whole transaction, not individual statements.

## Acceptance tests
- Full fill and partial fill at the limit; partial fill below buy limit releases price improvement correctly.
- Two sessions compete for the last 200 kg; only eligible stock can settle, no negative balances, no double-sale.
- Invalid price, quantity, mismatched variety or insufficient reservations: no writes survive.
- Force failure after stock or wallet update in an isolated test fixture; all trade, ledger, order, lot and wallet changes roll back.
- Reconcile debit and credit, stock conservation, available/reserved balances and outstanding orders after each case.

No schema, helper signatures or teammate-owned code changed by this document.
