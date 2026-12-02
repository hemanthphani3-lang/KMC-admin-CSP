# Municipal Geography Testing & Quality Assurance

## 1. Verification Layers Across Stack

| Suite | Scope Covered | Command |
| :--- | :--- | :--- |
| **Python Register & GIS QA** | Register parity (66 wards `1..66`), GeoJSON & GeoPackage build, invalid bowtie self-intersection rejection, out-of-Kakinada extent rejection, pairwise overlap (`> 100 m²`), duplicate detection, governance mismatch failure, clean adjacent boundary + jurisdiction gap test (`5` tests) | `$env:PYTHONPATH = "."; python -m pytest -v scripts/geography/tests/test_ward_geography.py` |
| **PostgreSQL pgTAP (`05_geography_governance.test.sql`)** | 66 ward slots count (`66`), `0` fabricated authoritative polygons, citizen `42501` block on boundary upload, out-of-extent `22023` block, officer `needs_review` keeps `geography_confirmed = false`, officer `42501` block on `approved_official`, commissioner approval flips `geography_confirmed = true` (`9` planned assertions) | Execute via Supabase local DB / `pg_prove supabase/tests/05_geography_governance.test.sql` when Docker is running |
| **TypeScript Shared Packages (`@kmc/shared-types`, `@kmc/validation-schemas`)** | 8 verification statuses, strict `isOfficialBoundaryConfirmed(...)`, WGS84 closed-ring & Kakinada extent validator (`extractAndValidateWardGeoJson`), rejection note length enforcement (`4` + `6` tests) | `npm run typecheck -w @kmc/shared-types; npm run test -w @kmc/shared-types; npm run typecheck -w @kmc/validation-schemas; npm run test -w @kmc/validation-schemas` |
| **Admin Web (`@kmc/admin-web`)** | Role gate navigation, `GisControlRoomPage` mapped/missing polygon counters & unconfirmed warning, `WardsManagementPage` out-of-extent client rejection & Commissioner approval visibility (`7` tests) | `npm run typecheck -w @kmc/admin-web; npm run test -w @kmc/admin-web` |
| **Citizen Mobile (`kmc_citizen_app`)** | Empty waste category Retry recovery, Drift caching, category selection, and `ReportDetailsScreen` confirmed official vs unconfirmed draft ward distinction (`7` tests) | `flutter analyze; flutter test` inside `apps/citizen-app` |
| **Staff Mobile (`kmc_staff_app`)** | Offline sync conflict/retry handling, PostGIS EWKB/GeoJSON parsing, `AssignedTasksScreen` ward filter chips & provisional ward notice (`8` tests) | `flutter analyze; flutter test` inside `apps/staff-app` |

## 2. Non-Regression Invariants

- Automated checks never alter or smooth user-uploaded geometries silently; overlaps above `100 m²` and uncovered gaps are explicitly reported.
- Admin Web and mobile apps must always degrade gracefully when boundary geometry is `NULL` (`missing_geometry = true`).
