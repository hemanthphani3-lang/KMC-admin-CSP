# Deployment & Environment Runbook — KMC Clean City

## 1. Environment Topology

| Environment | Purpose | Supabase Project | Admin Web | Mobile Builds | Intelligence API |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Local (`dev`)** | Developer build + pgTAP verification | Local Docker stack (`npx supabase start`) | Vite dev server (`localhost:5173`) | Flutter debug `--dart-define=ENV=dev` | Optional local Docker |
| **Staging (`staging`)** | QA, Playwright E2E, `k6` load testing, restore drills | Dedicated Staging Supabase project | Vercel Preview / Staging branch | Internal QA APK (`ENV=staging`) | Staging container |
| **Production (`prod`)** | Authorized KMC pilot / operations only | Dedicated Prod Supabase project (e.g., `ap-south-1`) | Vercel Production domain | Signed Release APK/AAB + iOS IPA | Optional Prod container |

> **Strict Rule**: Production credentials (`SUPABASE_SERVICE_ROLE_KEY`, database passwords, APNs signing keys, SMTP tokens) must **never** be used in local development or committed to git.

## 2. Deployment Pipeline (GitHub Actions)

1. **Pull Request Validation**:
   - Lint & type-check `packages/*` and `apps/admin-web`.
   - Build & apply migrations from scratch on ephemeral Postgres/PostGIS container + run `supabase/tests/*.sql` (`pgTAP`).
   - Run `vitest` (`admin-web`, `packages/*`), `flutter analyze` + `flutter test` (`citizen-app`, `staff-app`).
   - Run secret scan checking zero service-role patterns exist in `apps/*`.
2. **Staging Promotion (`main` merge)**:
   - `supabase db push` / `supabase migration up` against Staging.
   - `supabase functions deploy` for all Edge Functions.
   - Deploy `apps/admin-web` to Vercel Staging; run Playwright smoke suite against Staging.
3. **Production Release (Tagged Manual Approval)**:
   - Require pre-migration backup snapshot verification.
   - Apply idempotent forward SQL migrations (`supabase db push`), verify health & `job_execution_logs`, deploy Edge Functions, then promote Vercel Production build.
   - Rollback strategy: Every migration includes a documented paired compensating rollback SQL script or point-in-time recovery trigger procedure tested in Staging prior to Prod execution.

## 3. Secrets Inventory (Never in Source Control)

- **Client-Safe Public Variables**:
  - `VITE_SUPABASE_URL`, `VITE_SUPABASE_PUBLISHABLE_KEY` (Admin Web)
  - `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY` via `--dart-define` (Citizen & Staff Flutter Apps)
- **Server-Only Edge Function Secrets (Supabase Vault / Edge Secrets)**:
  - `SUPABASE_SERVICE_ROLE_KEY`
  - `INTERNAL_CRON_SECRET`
  - `SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`, `SMTP_PASS`
  - `APNS_KEY_ID`, `APNS_TEAM_ID`, `APNS_PRIVATE_KEY_P8`
  - `UNIFIED_PUSH_VAPID_PUBLIC_KEY`, `UNIFIED_PUSH_VAPID_PRIVATE_KEY`
  - `SENTRY_DSN`
