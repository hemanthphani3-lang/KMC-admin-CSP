# Current Repository Assessment, KMC Confirmation Items, and Implementation Backlog

## 1. Current Repository Assessment

Inspection of workspace `y:\CSP` at project inception shows:

| Dimension | Current State | Findings & Gaps |
| :--- | :--- | :--- |
| **Directory Contents** | Empty directory (`y:\CSP`) | No existing source code, migrations, packages, docs, or CI configuration exist. |
| **Version Control** | Not initialized | No `.git` repository, `.gitignore`, branch rules, or commit history yet. |
| **Backend Configuration** | Target Supabase project ref `puqkrrazzgkcgaedszds` identified via supplied publishable/anon credentials | No local `supabase/` configuration, migrations, Edge Functions, RLS policies, or pgTAP tests exist yet. Supabase CLI is not globally installed (`npx supabase` / local Docker PostgreSQL workflow must be established). |
| **Admin Website** | Missing | `apps/admin-web` needs clean initialization (Vite + React + TypeScript + Tailwind + shadcn/ui + MapLibre GL JS). |
| **Mobile Apps** | Missing | `apps/citizen-app` and `apps/staff-app` need separate Flutter projects with Drift/SQLite, Riverpod, `go_router`, and `flutter_secure_storage`. Flutter & Dart SDKs are present on the workstation. |
| **Shared Packages** | Missing | `packages/shared-types`, `packages/validation-schemas`, and `packages/api-contracts` must be created first so Phase 1+ backends and clients share canonical enums and schemas. |
| **Intelligence API** | Missing | `services/intelligence-api` is deferred to Phase 7 and must remain strictly optional. |
| **Local Tooling Inventory** | `git`, `node` (v25.2.1), `npm` (11.6.2), `python` (3.13.5), `docker` (29.5.3), `flutter`, `dart` present | `pnpm`, `yarn`, `supabase`, `uv`, and standalone `psql` are not globally on PATH. npm workspaces (native to npm 11) + `npx supabase` + Dockerized Postgres/PostGIS/pgTAP are viable without brittle global assumptions. |

### Immediate Technical Risks Identified at Inception
1. **Credential Hygiene**: Publishable/anon credentials were supplied at inception; **no `service_role` key** is present and none must ever be committed to git or bundled in client apps. Local development must isolate `.env.local` from staging/production environments.
2. **Authoritative Geography Missing**: No official KMC ward shapefile/GeoJSON boundary dataset or official locality registry is present in the repository. All geographic classification without an authorized municipal boundary file must be marked `unconfirmed`.
3. **Android Push Without Firebase**: Because Firebase Cloud Messaging (FCM) is strictly prohibited, an evaluated non-Firebase Android push transport (UnifiedPush via self-hosted/compliant distributor + foreground/in-app Realtime fallback) must be documented before Phase 5 implementation.

---

## 2. Assumptions Requiring Formal Confirmation from KMC

Before any authorized municipal pilot or production deployment, the following domain, legal, and operational parameters **must be confirmed in writing by Kakinada Municipal Corporation (KMC)**:

| ID | Category | Assumption / Open Question | Safe Interim Engineering Default |
| :--- | :--- | :--- | :--- |
| **KMC-01** | Geography | Authoritative KMC ward boundary polygons (number of wards, official ward codes/names, official EPSG/GeoJSON source, and jurisdiction outer perimeter). | Store `ward_boundary_versions` with `boundary_status = 'unconfirmed'` until verified official GIS data is imported. Tag auto-assigned wards as `geography_confirmed = false` when derived from unconfirmed boundaries. |
| **KMC-02** | Geography | Official list of localities / colonies / sanitation zones mapped to each ward. | Allow free-text landmark input + optional `locality_id` nullable FK; do not invent official locality rosters. |
| **KMC-03** | Governance | Official role mapping to KMC hierarchy (Commissioner, Chief Medical Officer / Sanitation Officer, Sanitary Inspectors / Ward Officers, Jawans / Supervisors, Sanitation Workers). | Implement the 7 canonical platform roles (`super_admin`, `commissioner`, `sanitation_officer`, `ward_officer`, `supervisor`, `sanitation_worker`, `citizen`) with configurable `service_targets` and scope mappings. |
| **KMC-04** | Operations | Official SLA response and resolution targets by waste category and priority (e.g., biomedical/hazardous vs. routine domestic overflow vs. construction debris). | Store SLA windows in database table `service_targets` with versioning (`configuration_history`) so KMC can configure approved hours without code changes. |
| **KMC-05** | Operations | Reopen policy window (how many days after `resolved` a citizen may reopen a complaint, and whether supervisor approval is needed to close reopened items). | Enforce a configurable parameter `reopen_window_days` (default provisional: 7 days) requiring mandatory reason text and photographic evidence. |
| **KMC-06** | Privacy & Legal | Data retention schedule for citizen PII, complaint photos, cleanup evidence, audit logs, and account deletion anonymization rules (DPDP Act 2023 alignment). | Implement `consent_records`, `data_subject_requests`, private Storage buckets with signed URLs, EXIF metadata stripping/redaction policy, and soft-delete/anonymization workflow preserving operational audit integrity. |
| **KMC-07** | Infrastructure | Data residency requirements, municipal domain DNS, SMTP/email provider, APNs Apple Developer Team credentials, and UnifiedPush distributor hosting policy. | Design provider-agnostic notification dispatcher interfaces and document deployment checklists for Supabase region selection (e.g., `ap-south-1` Mumbai). |
| **KMC-08** | Workforce Devices | Android OS minimum version, device memory profile for sanitation workers, and whether shared/pooled municipal phones or personal devices are used. | Target Android 8.0+ (API 26+) with low-RAM image compression (<= 1 MB target upload), explicit multi-user device registration checks, and clear logout warning when pending offline sync exists. |
| **KMC-09** | Duplicate & Abuse Policy | Threshold distance/time for automatic duplicate candidate flagging, and rules for handling suspicious/reused photos or out-of-jurisdiction submissions. | Flag candidate duplicates for **human review** (`report_duplicates`); never auto-delete or silently auto-reject reports without officer review. |
| **KMC-10** | Localization | Official Telugu terminology for waste categories, complaint statuses, and civic UI copy. | Provide structured English (`en`) and Telugu (`te`) ARB/JSON translation keys flagged for native municipal copy review before pilot launch. |

---

## 3. Ordered Implementation Backlog (Phases 0–8)

### Phase 0 — Requirements, Workflow Discovery & Architecture Documentation (Current)
- [x] Inspect existing workspace and local toolchain.
- [ ] Initialize Git repository, `.gitignore`, and root `README.md`.
- [ ] Complete all 15 required documents under `docs/` covering architecture, ERD, schema reference, API contracts, authorization matrix, threat model, state machine, offline sync, operations, testing, and research methodology.
- [ ] **Phase 0 Exit Gate**: All architecture, schema, state machine, security, and offline sync docs are internally consistent and reviewed against Section 2 non-negotiable rules.

### Phase 1 — Monorepo, Supabase Config, Schema, Migrations, Auth, RLS & Backend Tests
- [ ] Create workspace structure (`apps/*`, `packages/*`, `services/*`, `supabase/*`, `infrastructure/`).
- [ ] Implement `packages/shared-types`, `packages/validation-schemas`, and `packages/api-contracts`.
- [ ] Configure `supabase/config.toml` and `.env.example` (zero secrets).
- [ ] Write ordered PostgreSQL + PostGIS migrations (`0001_extensions_and_enums.sql` through `0010_functions_triggers_and_rls.sql`) covering all 33 required domain tables, constraints, triggers, GiST indexes, state machine RPCs, and RLS policies.
- [ ] Implement core Auth & Admin/Staff Edge Functions (`provision-staff-invite`, `accept-staff-invite`, `manage-user-status`, `register-citizen-profile`, `transition-complaint`, `submit-citizen-report`).
- [ ] Write synthetic development-only seed scripts clearly marked non-official (`supabase/seed/dev_synthetic_seed.sql`).
- [ ] Write and run **pgTAP** test suite verifying constraints, state machine invariants, spatial functions, and cross-role/cross-ward RLS isolation.
- [ ] **Phase 1 Exit Gate**: All migrations apply cleanly from scratch, pgTAP tests pass 100%, and unauthorized access attempts fail at DB/API layers.

### Phase 2 — Admin Website, Complaint Operations & GIS Control Room
- [ ] Scaffold `apps/admin-web` (Vite + React + TS + Tailwind + shadcn/ui + TanStack Query + React Hook Form + Zod + MapLibre GL JS).
- [ ] Implement secure Admin Auth (no public signup, MFA readiness, session timeout/revocation awareness, role-aware routes).
- [ ] Implement all 20 required Admin Modules backed exclusively by real Supabase queries/RPCs/Edge Functions (no hardcoded operational KPIs).
- [ ] Build GIS Control Room with MapLibre GL JS + PostGIS spatial RPCs (ward boundary status badges, clustering, hotspot layers, filters, repeat-location queries, geographic assignment).
- [ ] Add Vitest + React Testing Library unit/component tests and Playwright E2E tests (auth, cross-ward denial, verification, invalid transitions, concurrent assignment, audit logs, exports).
- [ ] **Phase 2 Exit Gate**: Web unit + Playwright integration tests pass against local/staging Supabase; zero console errors or exposed secrets.

### Phase 3 — Citizen Flutter Application
- [ ] Scaffold `apps/citizen-app` with clean modular architecture (Riverpod + `go_router` + `dio` + Drift/SQLite + `flutter_secure_storage` + `en`/`te` localization).
- [ ] Implement Splash/Onboarding, Registration, Email Verification gate, Login, Password Reset, and Account Deletion/Privacy Consent flows.
- [ ] Implement Waste Reporting flow: category selection, camera/gallery compression & MIME/size checks, GPS acquisition + accuracy readout, manual pin override, original vs corrected location history, idempotency key generation, and durable Drift offline draft persistence.
- [ ] Implement My Reports, Report Details, Status Timeline, Nearby Approved Info (anonymized/no citizen PII), Notifications, and Profile.
- [ ] Add Flutter widget, unit, and integration tests covering all Citizen test scenarios (denied GPS, poor accuracy, offline draft recovery, duplicate idempotency, unverified/suspended account, unauthorized cross-citizen access).
- [ ] **Phase 3 Exit Gate**: `flutter test` and integration tests pass; accessibility (Semantics, >=48dp touch targets, `en`/`te`) verified.

### Phase 4 — Sanitation Staff Flutter Application & Offline Synchronization
- [ ] Scaffold `apps/staff-app` as an independent Flutter application.
- [ ] Implement Staff Login (invite-only verified flow, suspended/transferred checks, logout guard with pending ops).
- [ ] Implement Drift/SQLite offline storage layer: cached assignments, local drafts, persistent `pending_actions` queue, persistent `pending_media_uploads` queue, `sync_operations` tracking, exponential backoff, conflict detection, and stale-assignment rejection.
- [ ] Implement Assigned Tasks, Task Details, Map/Navigation intent, Start Cleanup, Before/After Evidence capture, Task Checklist, Notes, Completion Submission, Pending Sync Center, Verification Status, Task History, Notifications, and Profile.
- [ ] Add comprehensive Staff tests covering offline sync conflicts, revoked assignments, two-device concurrency, incorrect device clock skew handling, and supervisor rework cycle.
- [ ] **Phase 4 Exit Gate**: All offline queue state-machine and Flutter tests pass; real-device/weak-network validation executed.

### Phase 5 — Evidence Verification, Notification Outbox, Escalations & Scheduled Jobs
- [ ] Implement private Storage bucket signed upload/read Edge Functions with MIME, byte size, magic-byte validation, and perceptual/cryptographic image hash computation (`sha256` + optional pHash for reuse detection).
- [ ] Implement Cleanup Verification & Rework workflow connecting Staff submissions to Supervisor/Officer review.
- [ ] Implement Notification Outbox worker Edge Function supporting `in_app`, `email`, `apns`, and `unified_push` (non-Firebase Android) with idempotency keys, retry backoff, and `notification_deliveries` tracking.
- [ ] Implement idempotent pg_cron / scheduled Edge Function jobs (`detect_overdue_reports`, `process_sla_escalations`, `send_verification_reminders`, `retry_notification_outbox`, `expire_staff_invitations`, `aggregate_daily_analytics`, `detect_stale_sync_devices`) logged to `job_execution_logs`.
- [ ] **Phase 5 Exit Gate**: Simulated storage/notification outages recover cleanly without duplicate deliveries; repeated job triggers remain idempotent.

### Phase 6 — Analytics, Monitoring, Audit & Backup Restoration
- [ ] Implement PostgreSQL materialized views / aggregation RPCs for all 13 documented KPIs with explicit numerators, denominators, date windows, and `data_freshness_at`.
- [ ] Integrate Sentry (sanitized PII scrubbing) and structured JSON request-ID logging across Edge Functions and Admin Web.
- [ ] Document and run actual database + storage backup & restore drill into an isolated recovery target, verifying integrity.
- [ ] **Phase 6 Exit Gate**: Analytics definitions validated by SQL tests; backup restoration drill completed and documented with measured RPO/RTO.

### Phase 7 — Optional Intelligence Service & Research
- [ ] Scaffold `services/intelligence-api` (Python 3.13 + FastAPI + Docker) strictly decoupled from core workflows.
- [ ] Implement non-blocking suggestion endpoints (category hint, image perceptual similarity assist, temporal hotspot forecast) storing `model_version`, `confidence`, and `predicted_at` with mandatory human review.
- [ ] Execute reproducible baseline evaluation per `docs/research/research-methodology.md`.
- [ ] **Phase 7 Exit Gate**: Disabling `intelligence-api` produces zero degradation to core reporting, assignment, cleanup, or verification flows.

### Phase 8 — Security Review, Load Testing, Release Preparation & Pilot Readiness
- [ ] Run full security audit (RLS penetration tests, Storage signed URL scope tests, JWT/MFA checks, secret scanning).
- [ ] Run `k6` load test starting at 100 concurrent report submissions plus concurrent admin triage and staff sync requests.
- [ ] Execute real Android hardware testing under throttled 2G/3G networks.
- [ ] Prepare release artifacts, pilot governance checklist, and KMC handover documentation without claiming official adoption prematurely.
