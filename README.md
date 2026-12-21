# Oracle PL/SQL Card Authorization, Settlement & Reconciliation Engine

Local Oracle AI Database 26ai Free project modeling card authorization holds, idempotent retries, batch settlement, status auditing, and root cause analysis (RCA).

## Project Structure
- `01_schema.sql` — Normalized tables (`card_accounts`, `card_auth_holds`, `card_ledger_entries`, `settlement_batch_lines`, `card_status_audit`, `rca_exception_log`) and composite index `idx_auth_card_ts_status (card_id, txn_ts, auth_status)`.
- `02_rca_logger.sql` — `pkg_rca_logger` using `PRAGMA AUTONOMOUS_TRANSACTION` so failure diagnostics survive caller rollbacks.
- `03_card_engine_pkg.sql` — `pkg_card_engine` implementing eligibility checks (`fn_check_card_eligibility`), idempotent authorization with `SELECT ... FOR UPDATE` row locking (`sp_authorize_txn`), hold reversal (`sp_reverse_auth`), and chunked batch settlement via `BULK COLLECT ... LIMIT 500` (`sp_settle_batch`).
- `04_triggers.sql` — `trg_card_status_audit` logging status transitions (`ACTIVE` -> `BLOCKED`) while keeping balance updates inside the package.
- `05_demo_and_rca.sql` — Repeatable end-to-end test harness, RCA summary query, and `DBMS_XPLAN.DISPLAY` check.

## Verified Demo Results
- `TXN-001` (4,500): Approved once on initial call and replay (`DUPLICATE_AUTH` logged, no double hold), then settled as a `DEBIT` ledger entry.
- `TXN-002` (2,000 auth vs. 2,350 settled): Flagged as `AMOUNT_MISMATCH`; hold of `2,000` remains reserved (`available_balance = 93500`, `hold_amount = 2000`).
- `TXN-999` (900 settled with no auth): Flagged as `ORPHAN_SETTLEMENT`.
- Card status change from `ACTIVE` to `BLOCKED` captured in `card_status_audit`.

## Key Design Trade-offs
- **Balance math in package, not triggers:** Keeps concurrency locks (`SELECT ... FOR UPDATE`) explicit and easier to trace during incidents.
- **Autonomous RCA logging:** Preserves replay and batch exception evidence even when business transactions roll back.
- **Optimizer note:** At 2 seeded rows, Oracle picks `TABLE ACCESS FULL` (cost 3) over `IDX_AUTH_CARD_TS_STATUS`; at scale, predicate types should match `txn_ts` (`TIMESTAMP`) via `CAST(TRUNC(SYSTIMESTAMP) AS TIMESTAMP)` to avoid implicit conversion.
