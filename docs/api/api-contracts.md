# API and Event Contract Plan — KMC Clean City

All client applications communicate exclusively with Supabase endpoints over HTTPS/TLS (`Authorization: Bearer <user_jwt>`, `apikey: <publishable_key>`). Every Edge Function request generates/propagates an `X-Request-Id` UUID logged in structured logs and `audit_logs`.

## 1. Standard Error Envelope

Every Edge Function and RPC wrapper returns a deterministic JSON error payload:

```json
{
  "error": {
    "code": "VERSION_CONFLICT",
    "message": "Report was modified by another operation. Refresh and retry.",
    "request_id": "550e8400-e29b-41d4-a716-446655440000",
    "details": {
      "expected_version": 2,
      "current_version": 3
    }
  }
}
```

Canonical error codes: `UNAUTHENTICATED` (401), `ACCOUNT_SUSPENDED` (403), `EMAIL_UNVERIFIED` (403), `FORBIDDEN_ROLE` (403), `FORBIDDEN_WARD_SCOPE` (403), `NOT_FOUND` (404), `INVALID_TRANSITION` (409), `STALE_ASSIGNMENT` (409), `VERSION_CONFLICT` (409), `DUPLICATE_IDEMPOTENCY_KEY` (200 idempotent replay or 409 mismatch), `VALIDATION_ERROR` (422), `RATE_LIMITED` (429), `STORAGE_UNAVAILABLE` (503).

---

## 2. Edge Functions (`supabase/functions/`)

### 2.1 Citizen Flows
| Endpoint (`POST /functions/v1/...`) | Caller | Purpose & Server Guarantees |
| :--- | :--- | :--- |
| `register-citizen-profile` | Public / New Citizen | Creates or validates citizen profile post-signup; strictly enforces `role = 'citizen'`, records `consent_records`, never accepts client-supplied roles. |
| `request-report-upload-url` | Verified Citizen | Validates active non-suspended verified user, MIME (`image/jpeg`,`image/png`,`image/webp`), byte size (`<= 5 MB`), returns short-lived signed PUT URL inside `report-media-private/{user_id}/{report_id}/...`. |
| `submit-citizen-report` | Verified Citizen | Idempotent (`idempotency_key`) report creation: verifies uploaded media exists & matches size/hash, runs PostGIS `ST_Contains` ward lookup, marks `geography_confirmed` & `out_of_jurisdiction`, computes perceptual hash flag if reused, generates `KMC-YYYY-NNNNNN` tracking number, writes `report_location_history`, `report_status_history`, `report_events`, and `notification_outbox`. |
| `update-citizen-report-pin` | Report Owner | Allows citizen to refine pin before assignment; records previous & new coordinate in `report_location_history` and re-evaluates ward lookup. |
| `reopen-citizen-report` | Report Owner | Validates `status = 'resolved'` and `now() <= resolved_at + reopen_window_days`, requires `reason_text`, transitions `resolved -> reopened -> under_review`. |
| `submit-data-subject-request` | Authenticated User | Files `account_deletion`, `data_export`, or `rectification` into `data_subject_requests` and `audit_logs`. |

### 2.2 Staff & Offline Sync Flows
| Endpoint (`POST /functions/v1/...`) | Caller | Purpose & Server Guarantees |
| :--- | :--- | :--- |
| `accept-staff-invite` | Invited Staff | Validates unexpired `pending` token hash, binds verified Supabase Auth user to `profiles` and pre-assigned `user_roles` (ward/team/role), marks invite `accepted`, writes `audit_logs`. |
| `request-evidence-upload-url` | Active Staff | Validates `assignments.is_current = true` and `assigned_worker_id = auth.uid()` (or team supervisor), returns signed PUT URL in `task-evidence-private/{ward_id}/{assignment_id}/...`. |
| `sync-staff-operation` | Active Staff | Handles offline queue (`start_assignment`, `submit_checklist`, `upload_evidence_meta`, `submit_cleanup`) with `client_operation_id` idempotency in `sync_operations`, optimistic locking, clock-skew telemetry (`server_now`), and `STALE_ASSIGNMENT` rejection if revoked/reassigned. |

### 2.3 Admin & Municipal Operations Flows
| Endpoint (`POST /functions/v1/...`) | Caller | Purpose & Server Guarantees |
| :--- | :--- | :--- |
| `provision-staff-invite` | Authorized Admin | Creates `staff_invitations` row with hashed token + expiry, sends invitation email, logs `audit_logs`. Rejects privilege escalation (`commissioner` cannot grant `super_admin`). |
| `manage-staff-invitation` | Authorized Admin | Resend (`resend_count++`), cancel, or expire invitation. |
| `manage-user-account` | `super_admin` / `commissioner` / `sanitation_officer` | Suspend, activate, deactivate, revoke sessions, or transfer ward/team assignment; updates `user_roles` & `profiles` immediately and logs `audit_logs`. |
| `transition-complaint` | Authorized Officer / Supervisor | Invokes server state machine for `under_review`, `verified`, `rejected`, `duplicate`, `resolved`, `rework_required`, `reopened` with optimistic `expected_version`. |
| `assign-complaint` | `ward_officer` / `supervisor` / `sanitation_officer` / `commissioner` / `super_admin` | Single or batch assignment with explicit per-item success/failure reporting (never partial silent corruption), verifies worker/team belongs to ward and is active, creates `assignments` (`is_current = true`), logs `assignment_history`, enqueues outbox notifications. |
| `export-operational-report` | Authorized Admin | Generates CSV/JSON export scoped strictly to user's permitted wards, inserts mandatory `data_access_logs` audit row before streaming data. |
| `get-signed-media-url` | Authorized Viewer | Checks ownership (citizen) or assignment/ward scope (staff/admin), logs `data_access_logs`, returns short-lived (120s) signed GET URL. |

### 2.4 System Workers & Scheduled Endpoints (`service_role` / Internal Cron Secret Only)
| Endpoint (`POST /functions/v1/...`) | Trigger | Purpose & Idempotency |
| :--- | :--- | :--- |
| `dispatch-notification-outbox` | `pg_cron` / Trigger | Claims `pending`/`failed` rows (`next_attempt_at <= now()`) with `FOR UPDATE SKIP LOCKED`, dispatches `in_app`, `email`, `apns`, `unified_push`, writes `notification_deliveries` using `dedupe_key`. |
| `run-scheduled-maintenance` | `pg_cron` (15m / hourly / daily) | Runs idempotent jobs (`detect_overdue_reports`, `process_sla_escalations`, `send_verification_reminders`, `expire_staff_invitations`, `aggregate_daily_analytics`, `detect_stale_sync_devices`) keyed by deterministic `run_key` in `job_execution_logs`. |

---

## 3. PostgreSQL RPC & Read APIs (PostgREST + RLS)

- **GIS Control Room RPCs**:
  - `get_ward_complaint_summary(p_from, p_to, p_status[], p_category_id)` — Ward counts, backlog, overdue count, `geography_confirmed` flag.
  - `get_complaint_clusters(p_bbox_geojson, p_zoom, p_filters)` — PostGIS `ST_ClusterDBSCAN` / grid clustering for MapLibre GL JS.
  - `get_repeat_location_hotspots(p_radius_m, p_min_count, p_days)` — Spatial repeat-dumping clusters (`ST_DWithin`).
  - `get_public_nearby_approved_reports(p_lat, p_lng, p_radius_m)` — Returns **anonymized** public markers (rounded coordinates / category / status / tracking prefix only — zero reporter PII, zero private photos).
- **Analytics RPCs**:
  - `get_operational_kpis(p_from, p_to, p_ward_id)` — Returns documented numerator, denominator, median (`percentile_cont(0.5)`), P90 (`percentile_cont(0.9)`), rework rate, reopen rate, and `data_freshness_at`.

---

## 4. Transactional Outbox Event Schema

Every state transition or escalation atomically inserts outbox rows with canonical `template_key` and structured `payload`:

| `event_type` / `template_key` | Channels | Payload Fields (No Secrets / Minimal PII) |
| :--- | :--- | :--- |
| `complaint.submitted` | `in_app`, `email` | `tracking_number`, `report_id`, `ward_name`, `submitted_at` |
| `complaint.verified` / `complaint.rejected` / `complaint.duplicate` | `in_app`, `email`, `apns`, `unified_push` | `tracking_number`, `new_status`, `reason_code`, `canonical_tracking_number` |
| `assignment.dispatched` / `assignment.revoked` | `in_app`, `apns`, `unified_push` | `assignment_id`, `tracking_number`, `ward_name`, `priority`, `due_at` |
| `cleanup.awaiting_verification` | `in_app`, `apns`, `unified_push` | `report_id`, `tracking_number`, `worker_name`, `submitted_at` |
| `cleanup.rework_required` / `cleanup.resolved` | `in_app`, `email`, `apns`, `unified_push` | `tracking_number`, `decision`, `reason_text` |
| `sla.breached_escalation` | `in_app`, `email` | `tracking_number`, `ward_name`, `sla_stage`, `overdue_minutes` |
| `staff.invitation_issued` | `email` | `full_name`, `role`, `ward_name`, `expires_at`, `invite_url` |

## 5. Realtime Subscriptions (Selective In-App Only)

Supabase Realtime (`postgres_changes` protected by RLS) is subscribed ONLY for active open UI views:
- **Admin Web**: `waste_reports` (filtered by authorized ward/status), `assignments`, `notifications` (`recipient_id = auth.uid()`).
- **Citizen App**: `waste_reports` (`reporter_id = auth.uid()`), `notifications` (`recipient_id = auth.uid()`).
- **Staff App**: `assignments` (`assigned_worker_id = auth.uid()` or supervised team), `notifications` (`recipient_id = auth.uid()`).

Realtime is **never** treated as guaranteed background push delivery.
