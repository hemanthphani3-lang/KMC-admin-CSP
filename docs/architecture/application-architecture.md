# Application & Monorepo Architecture — KMC Clean City

## 1. Monorepo Architecture

The repository enforces strict product separation while sharing immutable domain contracts:

```text
y:\CSP\
├── apps/
│   ├── admin-web/                 # Product 1: Municipal Operations & GIS Web App
│   ├── citizen-app/               # Product 2: Public Citizen Android-First App
│   └── staff-app/                 # Product 3: Sanitation Workforce Offline-First App
├── packages/
│   ├── shared-types/              # TypeScript enums, roles, statuses, DTO definitions
│   ├── validation-schemas/        # Zod schemas + canonical constraints mirrored to Dart
│   └── api-contracts/             # Edge Function & RPC payload/response specs + error codes
├── services/
│   └── intelligence-api/          # Optional Python FastAPI ML research service
├── supabase/
│   ├── config.toml                # Supabase CLI configuration
│   ├── migrations/                # Ordered SQL migrations (PostgreSQL + PostGIS + RLS)
│   ├── functions/                 # Edge Functions + shared Deno modules (_shared/)
│   ├── tests/                     # pgTAP database, state-machine, and RLS tests
│   └── seed/                      # Synthetic dev-only fixtures (never official KMC data)
├── infrastructure/
│   ├── github/workflows/          # CI/CD workflows (lint, test, pgTAP, deploy)
│   ├── k6/                        # 100+ concurrent submission & triage load tests
│   ├── docker/                    # Intelligence API & local testing containers
│   └── monitoring/                # Sentry, alert rules, health-check definitions
└── docs/                          # Complete engineering & operations documentation
```

### Separation Guarantee
- `apps/admin-web`, `apps/citizen-app`, and `apps/staff-app` **never share UI navigation or auth screens**.
- Citizen app validates on login that the account has `citizen` role (or appropriate non-privileged citizen profile) and rejects/isolates admin/staff misuse.
- Staff app requires an active staff role (`sanitation_worker` or `supervisor`) and active `staff_invitations` completion.
- Admin web permits only administrative/supervisory roles (`super_admin`, `commissioner`, `sanitation_officer`, `ward_officer`, `supervisor` where web access is authorized); citizens and field-only `sanitation_worker` accounts are denied admin portal session entry.

---

## 2. Product 1: KMC Admin Website (`apps/admin-web`)

- **Stack**: React 19, TypeScript, Vite, Tailwind CSS, shadcn/ui, TanStack Query, React Hook Form, Zod, MapLibre GL JS, Vitest, React Testing Library, Playwright.
- **Design Language**: Restrained civic-operations palette (light mode default, high-contrast neutral slate surface, clear status pills, accessible keyboard navigation, zero fake KPI widgets, zero decorative AI bloat).
- **Module Architecture** (`src/modules/`):
  1. `auth` — Login, MFA verification challenge, session expiry/revocation handling, password recovery.
  2. `overview` — Operational command metrics (verified against real backend aggregations with explicit freshness timestamps).
  3. `gis-control-room` — MapLibre GL JS + PostGIS GeoJSON/vector queries, ward boundary overlay (explicitly flagging unconfirmed vs verified boundaries), marker clustering, status/category/priority/time filters, hotspot heatmap/hex density, repeat-location spatial inspection, geographic assignment.
  4. `complaints` — Paginated triage table, full audit/location/status history inspector.
  5. `verification` — Triage workflow (`submitted -> under_review -> verified | rejected`).
  6. `duplicates` — Candidate duplicate comparison side-by-side (`verified -> duplicate` linked to canonical report).
  7. `wards` — Ward boundary version registry, confirmation status, active toggle.
  8. `localities` — Verified locality/zone management linked to wards.
  9. `staff` — Invitation issuance, expiry, resend, revocation, suspension, ward transfer.
  10. `teams` — Sanitation team roster management and supervisor mapping.
  11. `assignments` — Single/bulk assignment with optimistic locking and failure reporting.
  12. `cleanup-verification` — Before/after evidence review (`awaiting_verification -> resolved`).
  13. `rework` — Rework directive management (`awaiting_verification -> rework_required`) and SLA tracking.
  14. `sla-escalations` — `service_targets`, breach alerts, escalation queue.
  15. `analytics` — Documented KPI views with denominators, median/P90 resolution times, rework/reopen rates.
  16. `reports-exports` — Role-audited CSV/JSON exports logged in `data_access_logs`.
  17. `notifications` — Admin inbox + delivery diagnostics (`notification_outbox` / `notification_deliveries`).
  18. `audit-logs` — Immutable security and operational trail viewer.
  19. `configuration` — System parameters with `configuration_history` diffing.
  20. `security-controls` — Session revocation, incident review (`system_incidents`), data subject requests (`data_subject_requests`).

---

## 3. Product 2: Public Citizen Mobile App (`apps/citizen-app`)

- **Stack**: Flutter (Dart), Riverpod (`flutter_riverpod`), `go_router`, `dio`, Drift (`drift` + `sqlite3_flutter_libs`), `flutter_secure_storage`, `geolocator`, `maplibre_gl` (or lightweight OpenStreetMap-compliant MapLibre tile widget with clear non-authoritative boundary labeling), `image_picker` + local image compression (`flutter_image_compress`), `flutter_localizations` (`en`, `te`).
- **Folder Architecture** (`lib/`):
  - `core/` — Environment config (compile-time `--dart-define`), `Dio` client with Auth interceptor & request IDs, secure token storage, localization (`l10n/app_en.arb`, `l10n/app_te.arb`), accessibility helpers.
  - `data/local/` — Drift database (`draft_reports`, `cached_reports`, `cached_notifications`), schema migrations.
  - `features/auth/` — Onboarding, registration, email verification gate, login, password reset, verified email change, account deletion request.
  - `features/reporting/` — Category picker, camera/gallery capture + MIME/size/resolution checks, GPS acquisition + accuracy indicator, manual map pin correction recording `location_source` (`gps` vs `manual_pin`), durable offline draft autosave, idempotent submission (`idempotency_key`).
  - `features/reports/` — My Reports list, Report Details, full Status Timeline, Reopen flow (within policy window).
  - `features/public_map/` — Nearby approved anonymized summary view (strips all citizen PII, private photos, and exact house coordinates if policy requires jitter/ward summary).
  - `features/notifications/` — In-app notification feed + optional UnifiedPush/APNs device registration.
  - `features/profile/` — Language toggle (`en`/`te`), consent management (`consent_records`), privacy settings.

---

## 4. Product 3: Sanitation Staff Mobile App (`apps/staff-app`)

- **Stack**: Independent Flutter project using Riverpod, `go_router`, `dio`, Drift/SQLite, `flutter_secure_storage`, `geolocator`, local camera compression, `en`/`te` localization.
- **Folder Architecture** (`lib/`):
  - `core/` — Strict staff-only auth guard, device registration (`device_registrations`), clock-skew diagnostic awareness (server timestamp reconciliation), secure storage cleanup rules on verified logout.
  - `data/local/` — Drift tables: `cached_assignments`, `cached_task_checklists`, `pending_actions`, `pending_media_uploads`, `sync_operations`, `local_task_drafts`.
  - `features/tasks/` — Assigned Tasks list (filterable by priority/SLA), Task Details, external map/navigation launch, Start Cleanup (`assigned -> in_progress` or `rework_required -> in_progress`).
  - `features/execution/` — Before/After photo evidence capture, structured task checklist, completion notes, offline draft persistence.
  - `features/sync/` — Sync engine orchestrator, Pending Synchronization screen showing per-item states (`queued`, `uploading`, `retrying`, `rejected_stale`, `conflict`, `synced`), manual "Sync Now" trigger, logout guard preventing accidental loss of unsynced operations.
  - `features/history/` — Completed/verified task history & rework feedback view.
  - `features/notifications/` & `features/profile/` — Shift alerts, ward/team assignment info (read-only), language preferences.

---

## 5. Shared Packages & Contract Parity

Because TypeScript (`admin-web`, Edge Functions) and Dart (`citizen-app`, `staff-app`) run across different runtimes:
1. `packages/shared-types` defines canonical JSON/TS definitions for all enums (`user_role`, `report_status`, `report_priority`, `location_source`, `media_type`, `sync_status`, `notification_channel`).
2. `packages/validation-schemas` defines Zod schemas and canonical limits (e.g., max upload size 5 MB, allowed MIME types `image/jpeg`, `image/png`, `image/webp`, description max length, GPS accuracy thresholds).
3. `packages/api-contracts` houses machine-readable JSON schemas / contract fixtures and a Dart generator/validator check in CI so TypeScript, SQL enums, and Dart enums never drift out of sync.
