# Monitoring, Observability & Scheduled Reliability — KMC Clean City

## 1. Telemetry & Structured Logging

- **Correlation (`X-Request-Id`)**: Every API call from `admin-web`, `citizen-app`, or `staff-app` attaches/receives a UUID `request_id`. Edge Functions log single-line structured JSON:
  `{ "ts", "level", "request_id", "function_name", "actor_role", "ward_id", "duration_ms", "status_code", "error_code" }`
  (never logging passwords, JWT tokens, email bodies, or full citizen PII).
- **Error Tracking (Sentry)**: Integrated into `admin-web`, `citizen-app`, `staff-app`, and Edge Functions with strict `beforeSend` scrubbing of `Authorization`, `apikey`, GPS precision where not authorized, and personal phone/email fields.
- **API Latency & Database Health**: Track P50/P95/P99 latency for `submit-citizen-report`, `sync-staff-operation`, and GIS cluster RPCs; monitor Postgres connection saturation, slow queries (`pg_stat_statements`), and GiST index bloat.
- **Storage & Notification Failure Tracking**: Any elevated Storage 5xx rate or `notification_outbox` `dead_letter` surge automatically opens a row in `system_incidents`.

## 2. Documented Operational KPIs (Analytics Integrity)

Every dashboard KPI must display its **date window**, **denominator**, and **`data_freshness_at`** timestamp. Raw closure volume is never rewarded in isolation:

| KPI | Numerator | Denominator | Window / Notes |
| :--- | :--- | :--- | :--- |
| **Total Reports** | Count of non-soft-deleted `waste_reports` | N/A (absolute count) | Filterable by `submitted_at` & ward |
| **Verified Reports** | Count reaching `verified` or downstream valid states (excluding `rejected`, `duplicate`) | Total triaged reports (`verified + rejected + duplicate`) | Measures signal validity |
| **Resolution Rate** | Reports in `resolved` (excluding currently `reopened`) | Verified non-duplicate reports (`verified` minus `duplicate`) | Never rewards unverified closures |
| **Median & P90 Resolution Time** | `percentile_cont(0.5 / 0.9)` of `resolved_at - submitted_at` | All resolved reports in window | Uses median/P90 rather than skewed arithmetic mean |
| **Overdue Reports** | Open reports where `now() > sla_due_at` | All active non-terminal reports | Driven by `service_targets` |
| **Reopened Rate** | Reports with `reopen_count > 0` | All reports that reached `resolved` | Flags premature closures |
| **Rework Rate** | Assignments/reports with `rework_count > 0` | All cleanup submissions reviewed | Flags low-quality field work |
| **Ward Backlog & Team Workload** | Active non-terminal reports per `ward_id` / active assignments per `team_id` | N/A | Real-time operational queue |
| **Assignment-to-Start Time** | Median `(started_at - assigned_at)` | Started assignments in window | Workforce responsiveness |
| **Completion-to-Verification Time** | Median `(verified_at - submitted_at)` on `cleanup_verifications` | Verified cleanups in window | Supervisor review bottleneck |
| **Repeat Hotspot Rate** | Reports spatially clustered within `50m` of >= 2 prior distinct reports over 30 days | Total verified reports in window | PostGIS `ST_DWithin` check |

## 3. Idempotent Scheduled Jobs (`pg_cron` -> `run-scheduled-maintenance`)

All scheduled jobs execute via deterministic `run_key` (`<job_name>:<iso_window_bucket>`) inserted into `job_execution_logs` (`UNIQUE (run_key)`):

| Job Name | Cadence | Purpose |
| :--- | :--- | :--- |
| `retry_notification_outbox` | Every 1 min | Dispatches due `pending`/`failed` outbox items with `FOR UPDATE SKIP LOCKED`. |
| `detect_overdue_reports` | Every 15 min | Records `warning` / `breached` in `report_sla_events` (deduped by `dedupe_key`). |
| `process_sla_escalations` | Every 15 min | Escalates overdue assignments/verifications to `ward_officer` / `sanitation_officer` via outbox. |
| `send_verification_reminders` | Hourly | Reminds supervisors of `awaiting_verification` items exceeding `verification_sla_minutes`. |
| `expire_staff_invitations` | Hourly | Marks `pending` invitations past `expires_at` as `expired`. |
| `detect_stale_sync_devices` | Every 6 hours | Flags active staff devices with prolonged unsynced state or extreme clock drift (`> 5 min`) in monitoring views. |
| `aggregate_daily_analytics` | Daily 01:00 IST | Refreshes analytics materialized views and records `data_freshness_at`. |
