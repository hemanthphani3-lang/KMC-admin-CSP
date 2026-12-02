# Test Strategy & Verification Plan — KMC Clean City

No feature is marked complete or production-ready without passing automated verification at the matching test layer.

## 1. Testing Pyramid & Tooling

| Layer | Target | Tooling | Execution Environment |
| :--- | :--- | :--- | :--- |
| **Database & Authorization** | Schema constraints, triggers, PostGIS lookups, state machine transitions, RLS cross-role/cross-ward isolation, audit immutability | **pgTAP** + SQL assertions | Local Docker PostgreSQL / CI Ephemeral DB |
| **Edge Functions & Contracts** | Validation schemas, auth checks, signed upload guards, outbox idempotency, error envelopes | **Deno Test** + **Vitest** (packages) | Local Supabase Edge runtime / CI |
| **Admin Website (Unit/UI)** | Form validation, state hooks, permission guards, GIS component rendering, error/empty states | **Vitest** + **React Testing Library** | Node / jsdom |
| **Admin Website (E2E)** | Full workflows against live local/staging Supabase | **Playwright** | Headless Chromium |
| **Citizen & Staff Mobile** | Riverpod providers, Drift SQLite offline queues, backoff/conflict logic, widget accessibility (`en`/`te`) | **Flutter Test** (`flutter_test`) + **Flutter Integration Test** | VM + Android Emulator + Real Hardware |
| **Load & Resilience** | 100+ concurrent report submissions, triage contention, duplicate idempotency storms | **k6** | Staging environment (never prod) |

---

## 2. Mandatory Test Scenarios (Section 17 Traceability)

### Admin Tests (`pgTAP` + `Vitest` + `Playwright`)
- Login flow, session expiry handling, MFA enforcement hook, session revocation enforcement.
- Unauthorized admin action (citizen/worker attempting admin portal or RPC -> `403`).
- Cross-ward isolation (Ward A officer inspecting/verifying/assigning Ward B complaint -> `403` / empty RLS).
- Complaint verification (`submitted -> under_review -> verified | rejected`).
- Invalid state transition (`submitted -> resolved` -> `409 INVALID_TRANSITION`).
- Concurrent assignment (two officers assigning simultaneously -> one succeeds, second receives `409 VERSION_CONFLICT`).
- Bulk assignment partial failure reporting (valid item assigns, invalid/out-of-ward item returns explicit error without corrupting batch).
- Audit history completeness and append-only immutability.
- Unauthorized export attempt blocked and authorized export recorded in `data_access_logs`.
- Notification outage tolerance (complaint state succeeds even if outbox provider is offline).
- Stale dashboard data awareness (freshness timestamp displayed; query failure shows explicit error state, never fake zeros).

### Citizen Tests (`flutter_test` + `integration_test` + `pgTAP`)
- Citizen registration -> forced `citizen` role -> email verification gate blocks pre-verification submission.
- Password recovery and verified email change flow.
- Suspended account blocked immediately on report submission and private read.
- Location permission denied -> graceful fallback to manual pin + `location_source = 'manual_pin'`.
- Poor GPS accuracy (`> 50m` warning) + manual pin adjustment preserving both `original_location` and `current_location` in `report_location_history`.
- Interrupted image upload -> durable Drift draft retained for resume.
- Duplicate submission -> same `idempotency_key` returns original tracking number cleanly.
- Unauthorized access to another citizen's report/media -> rejected by RLS & signed URL guard.
- Offline draft recovery across app termination/restart.

### Staff Tests (`flutter_test` + `integration_test` + `pgTAP`)
- Expired staff invitation cannot be accepted; resend/cancel behaves accurately.
- Suspended staff blocked from fetching new tasks or syncing completions.
- Assignment revoked/reassigned while offline -> server returns `409 STALE_ASSIGNMENT`; local queue surfaces explicit conflict without overwriting server assignment.
- Duplicate task submission -> same `client_operation_id` produces `duplicate_noop`.
- Two devices acting on one assignment -> optimistic lock rejects second device (`VERSION_CONFLICT`).
- Interrupted evidence upload -> resumable `pending_media_uploads` queue.
- Incorrect device clock -> server timestamps govern SLA & `last_server_clock_offset_ms` recorded.
- GPS spoofing / large distance discrepancy -> distance warning recorded on `task_evidence` for supervisor inspection.
- Ward transfer -> old ward tasks inaccessible; new ward tasks visible immediately.
- Logout with pending offline operations -> explicit warning dialog prevents accidental data loss.
- Supervisor rework -> `awaiting_verification -> rework_required` increments `rework_count` and re-enables worker completion cycle.

### System & Chaos Tests (`k6` + CI + Staging Drills)
- **100-Concurrent-Report Load Test (`k6`)**: Validate p95 latency, zero deadlocks, zero duplicate tracking numbers, accurate PostGIS spatial queries under load.
- **Database / Storage / Notification Outages**: Verified fallback/retry behaviors without corrupting transactions.
- **Repeated Scheduled Jobs**: Invoking `run-scheduled-maintenance` twice for the same window logs `skipped_duplicate` with zero duplicate escalations.
- **Database Migration Rollback & Backup Restoration**: Verified clean migration up + isolated staging backup restoration test (DB + Storage objects).
- **Weak Network & Real Hardware**: Testing on physical low-end Android devices under throttled 2G/3G profiles before pilot release.
