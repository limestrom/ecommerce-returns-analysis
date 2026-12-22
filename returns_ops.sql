-- Returns Ops | SQLite | fictional data only
-- Intended for a new, empty SQLite database. No existing tables are modified.
PRAGMA foreign_keys = ON;
BEGIN;
CREATE TABLE returns (
  return_id TEXT PRIMARY KEY NOT NULL,
  order_line_id TEXT NOT NULL,
  received_on TEXT CHECK (received_on IS NULL OR
    (date(received_on, '+0 days') IS NOT NULL AND received_on = date(received_on, '+0 days'))),
  approved_minor INTEGER NOT NULL CHECK (typeof(approved_minor) = 'integer' AND approved_minor >= 0),
  state TEXT NOT NULL CHECK (state IN ('requested','received','rejected','closed'))
);
CREATE TABLE refund_events (
  event_id TEXT PRIMARY KEY NOT NULL,
  return_id TEXT NOT NULL REFERENCES returns(return_id),
  posted_on TEXT NOT NULL CHECK (date(posted_on, '+0 days') IS NOT NULL AND posted_on = date(posted_on, '+0 days')),
  event_type TEXT NOT NULL CHECK (event_type IN ('refund','reversal')),
  amount_minor INTEGER NOT NULL CHECK (typeof(amount_minor) = 'integer' AND amount_minor > 0)
);
INSERT INTO returns VALUES
 ('R01','O01-1','2026-12-20',120000,'received'),
 ('R02','O02-1','2026-12-24',50000,'received'),
 ('R03','O03-1','2026-12-28',79000,'received'),
 ('R04','O04-1','2026-12-18',64000,'closed'),
 ('R05','O05-1',NULL,0,'requested'),
 ('R06','O06-1','2026-12-17',0,'rejected'),
 ('R07','O07-1','2026-12-23',10000,'closed'),
 ('R08','O08-1','2026-12-26',12000,'received'),
 ('R09','O09-1','2026-12-23',18000,'received'),
 ('R10','O10-1',NULL,20000,'received');
INSERT INTO refund_events VALUES
 ('E01','R01','2026-12-22','refund',40000),
 ('E02','R01','2026-12-24','reversal',10000),
 ('E03','R04','2026-12-20','refund',64000),
 ('E04','R03','2027-01-02','refund',79000),
 ('E05','R07','2026-12-25','refund',4000),
 ('E06','R08','2026-12-27','refund',15000),
 ('E07','R09','2026-12-24','reversal',2000);
CREATE INDEX refund_events_return_date_idx ON refund_events(return_id, posted_on);

CREATE VIEW report_config AS SELECT '2026-12-31' AS as_of;
CREATE VIEW return_snapshot AS
WITH posted AS (
 SELECT e.return_id,
        SUM(CASE e.event_type WHEN 'refund' THEN e.amount_minor ELSE -e.amount_minor END) AS net_paid_minor
 FROM refund_events e CROSS JOIN report_config c
 WHERE e.posted_on <= c.as_of
 GROUP BY e.return_id
)
SELECT r.*, c.as_of,
       CAST(julianday(c.as_of)-julianday(r.received_on) AS INTEGER) AS age_days,
       COALESCE(p.net_paid_minor,0) AS net_paid_minor,
       r.approved_minor-COALESCE(p.net_paid_minor,0) AS balance_minor
FROM returns r CROSS JOIN report_config c
LEFT JOIN posted p ON p.return_id = r.return_id;

CREATE VIEW refund_queue AS
SELECT return_id, received_on, date(received_on, '+7 days') AS due_on,
       age_days, approved_minor, net_paid_minor, balance_minor,
       CASE WHEN age_days > 7 THEN 'OVERDUE'
            WHEN age_days = 7 THEN 'DUE_TODAY'
            ELSE 'WITHIN_SLA' END AS sla_status
FROM return_snapshot
WHERE state = 'received' AND age_days >= 0 AND balance_minor > 0 AND net_paid_minor >= 0;

CREATE VIEW refund_exceptions AS
SELECT 'ACTION' AS priority, 'MISSING_OR_FUTURE_RECEIPT' AS reason, return_id, NULL AS event_id, NULL AS amount_minor
FROM return_snapshot WHERE state IN ('received','closed') AND (age_days IS NULL OR age_days < 0)
UNION ALL
SELECT 'ACTION','CLOSED_WITH_BALANCE',return_id,NULL,balance_minor
FROM return_snapshot WHERE state = 'closed' AND balance_minor > 0
UNION ALL
SELECT 'ACTION','OVER_REFUND',return_id,NULL,-balance_minor
FROM return_snapshot WHERE balance_minor < 0
UNION ALL
SELECT 'ACTION','NEGATIVE_NET_REFUND',return_id,NULL,-net_paid_minor
FROM return_snapshot WHERE net_paid_minor < 0
UNION ALL
SELECT 'INFO','FUTURE_POSTING',e.return_id,e.event_id,e.amount_minor
FROM refund_events e CROSS JOIN report_config c WHERE e.posted_on > c.as_of;
COMMIT;

-- 1. Operational work queue
SELECT * FROM refund_queue ORDER BY age_days DESC, return_id;
-- 2. Metrics reconcile to this exact queue; exceptions are not added to open totals
SELECT c.as_of, COUNT(q.return_id) AS open_returns,
       COALESCE(SUM(q.balance_minor),0) AS open_minor,
       COUNT(CASE WHEN q.sla_status='OVERDUE' THEN 1 END) AS overdue_returns,
       COALESCE(SUM(CASE WHEN q.sla_status='OVERDUE' THEN q.balance_minor END),0) AS overdue_minor,
       COUNT(CASE WHEN q.sla_status='DUE_TODAY' THEN 1 END) AS due_today_returns,
       COALESCE(SUM(CASE WHEN q.sla_status='DUE_TODAY' THEN q.balance_minor END),0) AS due_today_minor,
       (SELECT COUNT(DISTINCT return_id) FROM refund_exceptions WHERE priority='ACTION') AS review_returns
FROM report_config c LEFT JOIN refund_queue q ON 1=1 GROUP BY c.as_of;
-- 3. Review and informational items; multiple flags can apply to one return
SELECT * FROM refund_exceptions ORDER BY priority, reason, return_id, event_id;
