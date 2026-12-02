# Complaint State Machine Specification — KMC Clean City

All complaint status changes are governed strictly by a **server-side transactional state machine** implemented inside PostgreSQL (`public.transition_waste_report(...)`). Untrusted client apps (`admin-web`, `citizen-app`, `staff-app`) are denied direct `UPDATE` privileges on `waste_reports.status`.

## 1. Canonical States & Transitions

```mermaid
stateDiagram-v2
    [*] --> submitted : "Citizen creates report (idempotent)"
    submitted --> under_review : "Officer claims/starts triage"

    under_review --> verified : "Officer confirms valid report"
    under_review --> rejected : "Officer rejects (reason required)"

    verified --> assigned : "Officer/Supervisor assigns team/worker"
    verified --> duplicate : "Officer links canonical report"

    assigned --> in_progress : "Assigned staff starts cleanup"
    in_progress --> cleanup_submitted : "Assigned staff submits evidence + checklist"
    cleanup_submitted --> awaiting_verification : "Evidence validated into verification queue"

    awaiting_verification --> resolved : "Supervisor/Officer approves cleanup"
    awaiting_verification --> rework_required : "Supervisor/Officer rejects cleanup (reason required)"

    rework_required --> in_progress : "Assigned staff resumes rework"

    resolved --> reopened : "Citizen/Officer reopens (reason + evidence)"
    reopened --> under_review : "Re-enters triage preserving full history"
```

## 2. Transition Matrix & Guard Conditions

| From Status | To Status | Authorized Actors | Required Payload / Guards | Side Effects (Atomic Transaction) |
| :--- | :--- | :--- | :--- | :--- |
| `(new)` | `submitted` | `citizen` (verified & active) | Valid `category_id`, `idempotency_key`, coordinates (`SRID 4326`), `location_source`, `location_accuracy_m` | Generates unique tracking number (`KMC-YYYY-NNNNNN`), runs PostGIS ward lookup (`geography_confirmed`), records `report_location_history`, `report_status_history`, `report_events`, `notification_outbox`. |
| `submitted` | `under_review` | `ward_officer` (in ward), `sanitation_officer`, `commissioner`, `super_admin` | Optimistic lock `expected_version` matches | Updates `waste_reports.status`, logs `report_status_history`, `audit_logs`. |
| `under_review` | `verified` | `ward_officer` (in ward), `sanitation_officer`, `commissioner`, `super_admin` | Optional priority adjustment, confirmed ward check | Sets `verified_at`, computes `sla_due_at` from `service_targets`, notifies citizen (`in_app` / push). |
| `under_review` | `rejected` | `ward_officer` (in ward), `sanitation_officer`, `commissioner`, `super_admin` | Mandatory `reason_code` and `reason_text` (>= 10 chars) | Terminal for this pass; notifies citizen with rejection reason; logs audit. |
| `verified` | `duplicate` | `ward_officer` (in ward), `sanitation_officer`, `commissioner`, `super_admin` | Mandatory `canonical_report_id` (existing non-duplicate report, `<> report_id`) + `reason_text` | Inserts/updates `report_duplicates` (`status = 'confirmed'`), preserves complaint record (never deleted), notifies citizen. |
| `verified` | `assigned` | `ward_officer` (in ward), `supervisor` (in ward), `sanitation_officer`, `commissioner`, `super_admin` | Valid active `team_id` and/or `assigned_worker_id` in scope | Inserts `assignments` (`is_current = true`), logs `assignment_history`, sets `assigned_at`, enqueues push/in-app to worker & supervisor. |
| `assigned` | `in_progress` | Assigned `sanitation_worker` or team `supervisor` (active assignment check) | `assignments.is_current = true` & `assignments.status = 'active'` & `actor` matches assignment | Updates `assignments.status = 'in_progress'`, `started_at = now()`, logs `assignment_history` and `report_status_history`. |
| `in_progress` | `cleanup_submitted` | Assigned `sanitation_worker` or team `supervisor` | At least 1 validated `before` and 1 `after` `task_evidence` photo + all required `task_checklists` marked completed | Updates `assignments.status = 'completed_pending_review'`, `submitted_at = now()`, creates `cleanup_verifications` (`pending`). |
| `cleanup_submitted` | `awaiting_verification` | System trigger / Edge Function intake / `supervisor` | Uploaded evidence objects confirmed intact | Transitions atomically into supervisor verification queue; enqueues supervisor notification. |
| `awaiting_verification` | `resolved` | `supervisor` (in ward/team), `ward_officer` (in ward), `sanitation_officer`, `commissioner`, `super_admin` (NEVER `sanitation_worker` or `citizen`) | `cleanup_verifications` approved (`checklist_verified = true`, `evidence_verified = true`) | Marks `assignments.status = 'verified_resolved'`, sets `resolved_at`, closes open SLA timers, notifies citizen & worker. |
| `awaiting_verification` | `rework_required` | `supervisor` (in ward/team), `ward_officer` (in ward), `sanitation_officer`, `commissioner`, `super_admin` | Mandatory `reason_text` explaining deficiency | Increments `rework_count`, sets `assignments.status = 'rework_required'`, updates `cleanup_verifications.decision = 'rework_required'`, notifies worker. |
| `rework_required` | `in_progress` | Assigned `sanitation_worker` or `supervisor` | Current active assignment (`status = 'rework_required'`) | Updates `assignments.status = 'in_progress'`, logs `assignment_history`. |
| `resolved` | `reopened` | Report `reporter_id` (`citizen`, within `reopen_window_days`) OR `ward_officer` / `sanitation_officer` / `commissioner` / `super_admin` | Mandatory `reason_text`; citizen reopen requires `now() <= resolved_at + reopen_window_days` | Increments `reopen_count`, sets `assignments.is_current = false` (or retains archive), preserves prior history untouched. |
| `reopened` | `under_review` | System/Officer intake (`ward_officer`, `sanitation_officer`, `commissioner`, `super_admin`) | Active reopened record | Moves back into officer triage queue while preserving `reopen_count` and full prior timeline. |

## 3. Concurrency, Idempotency & Invariants

1. **Optimistic Concurrency**: Every transition checks `WHERE id = p_report_id AND version = p_expected_version`. Mismatch raises SQLSTATE `40001` (`VERSION_CONFLICT`) so two officers or two staff devices cannot silently overwrite each other.
2. **Database Transaction Atomicity**: Status change, `report_status_history`, `report_events`, `audit_logs`, and `notification_outbox` run in one transaction.
3. **Self-Resolution Prevention**: PostgreSQL explicitly blocks `sanitation_worker` from executing `awaiting_verification -> resolved` and additionally blocks the worker who submitted cleanup from verifying their own cleanup unless an explicit emergency commissioner override policy exists (disabled by default).
4. **History Immutability**: RLS + `BEFORE UPDATE OR DELETE` trigger on `report_status_history`, `report_location_history`, and `audit_logs` rejects any mutation or deletion even by privileged database clients.
