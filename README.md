# Returns Ops: Refund Backlog & SLA

A business-analysis and SQLite portfolio case. **All data and SLA rules are fictional.**

## Decision

The returns lead needs a daily answer: which received returns still need money sent back, which are overdue, and which should be reviewed before anyone triggers a payment? This report separates the follow-up queue from suspect records so the open amount does not mix pending tasks with data-quality issues.

## Rules and data

One row in `returns` represents a return against an order line. Multiple signed ledger entries can affect it: a refund increases the amount paid; a reversal decreases it. Money is stored as integer kuruş (TRY only). Only events posted on or before the snapshot date, 31 December 2026, affect the balance. The report uses the receipt date plus seven calendar days: day 7 is due today, day 8 is overdue. Weekends and holidays are not excluded.

The operational queue includes only received, date-valid returns with positive remaining balances and nonnegative net refunds. Closed rows with open balances, over-refunds, negative net refunds and missing/future receipt dates go to review; they are not recommended for payment by this report. Future postings are informational. The KPI counts unique action-review returns, not flags. No automatic payment or case updates are performed.

## Run locally

Open a new empty database with SQLite; from this folder run:

```sh
sqlite3 -header -column :memory: < returns_ops.sql
```

Read the output in order: queue, KPI summary, exception and informational rows. Even when deployed elsewhere, treat a change to the reporting date as a new snapshot: this demo does not track historical state transitions, prior approved amounts, or dates on which facts first became known.

## Acceptance criteria

| ID | Scenario | Expected result |
|---|---|---|
| AC01 | Received R01–R03; settled R04; requested R05; rejected R06 | Only R01–R03 in the operational queue. |
| AC02 | At Dec 31, R02 was received Dec 24; if the same eligible return instead arrived Dec 23 | Actual R02 is due today (day 7); alternate date would be overdue (day 8, illustrative). |
| AC03 | R01: 1,200 TRY approved, 400 refunded, 100 reversed | Net paid 300 TRY, open 900 TRY, overdue at day 11. |
| AC04 | R03 has a Jan 2 posting | Open 790 TRY on Dec 31; posting appears as informational only. |
| AC05 | Closed balance R07; over-refund R08; negative net R09; missing receipt date R10 | Four unique action-review returns; none enters payment follow-up. |
| AC06 | Reconcile the monitor to the queue | Open: 3 / 2,190 TRY. Overdue: 1 / 900 TRY. Due today: 1 / 500 TRY. |

### Verified SQLite output

| Return | Age | Status | Open TRY |
|---|---:|---|---:|
| R01 | 11 | Overdue | 900 |
| R02 | 7 | Due today | 500 |
| R03 | 3 | Within SLA | 790 |

Follow up on R01 first, then escalate R02 before it becomes overdue. Separately reconcile the 60 TRY balance on closed R07, the 30 TRY over-refund on R08, the 20 TRY net reversal on R09, and R10's missing receipt date. Leave R03's future posting out of today's ledger.

## Beyond the demo

For production, agree on the SLA clock, define the approval and closing workflows, validate imported dates and processor event IDs, and reconcile the report with the payment provider. To reconstruct historical snapshots, add dated state transitions and an ingestion timestamp. This demo reports today's open backlog, not a historical on-time refund rate. No real customers, employers, or production records were used.
