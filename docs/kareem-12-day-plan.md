# Kareem — 12-day development plan
16–27 December 2026. Target shares describe planned effort, not actual completion. All dates are targets; integration depends on teammate interfaces. Work only on feature/trading-interface; use genuine commits for actual changes, no scheduled or fabricated activity.

| Day | Date | Effort | Deliverable |
|---|---|---:|---|
| 1 | Dec 16 | 7% | Market model, deterministic demo fixture and tests; settlement contract draft |
| 2 | Dec 17 | 12% | Visual identity, responsive trading terminal shell, navigation and CSS tokens |
| 3 | Dec 18 | 13% | Dashboard widgets, trade tape, price charts and order-book rendering |
| 4 | Dec 19 | 8% | Market crash demo, animations, empty/error states and accessible controls |
| 5 | Dec 20 | 4% | Review GUI, fix responsive issues, coordinate API and SQL signatures |
| 6 | Dec 21 | 14% | Implement atomic settlement against agreed schema and helpers |
| 7 | Dec 22 | 11% | Row locking, partial fills, reservation refunds, rollback handling |
| 8 | Dec 23 | 8% | MySQL transaction and two-session concurrency tests; reconciliation |
| 9 | Dec 24 | 5% | Settlement queries, documentation, explain plans where applicable |
| 10 | Dec 25 | 8% | Connect GUI to Ali's API; verify actual trade/price/history flows |
| 11 | Dec 26 | 6% | End-to-end regression, error cases, presentation polish |
| 12 | Dec 27 | 4% | Final demo rehearsal, evidence, individual reflection and PR |

If schema/API work is delayed, swap independent GUI/testing days forward. Never invent database integration or test results. No automatic execution is scheduled.
