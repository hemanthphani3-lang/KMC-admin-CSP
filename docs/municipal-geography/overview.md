# KMC Clean City — 66-Ward Municipal Geography Overview

## 1. Objective & Truthfulness Standard

Kakinada Municipal Corporation (KMC) transitions to a **66-ward electoral delimitation** for the 2026 Phase-II municipal elections. This module integrates a source-traceable 66-ward register, automated WGS84/UTM-44N GIS quality assurance, PostGIS database governance controls, Admin Web boundary approval tooling, and Citizen/Staff boundary-awareness UI into KMC Clean City.

All engineering and research outputs adhere to a strict anti-fabrication policy:
- No official ward names, cardinal Gazette descriptions, locality lists, adjoining ward lists, or polygon geometries are invented.
- Draft or manually digitized boundaries never automatically receive `is_authoritative = true` or `geography_confirmed = true`.
- Spatial complaint classification trusts only rows where `is_authoritative = true`, `boundary_status = 'verified_official'`, and `verification_status = 'municipally_approved'` (and `boundary_geom IS NOT NULL`).

## 2. Architecture & Component Map

| Layer | Implementation Artifacts |
| :--- | :--- |
| **Archived Official Sources** | `docs/municipal-geography/sources/APSEC_*.pdf` |
| **66-Ward Register & Extractor** | `scripts/geography/build_ward_register.py`, `docs/municipal-geography/data/kakinada_ward_register.{json,csv,md}` |
| **GIS Validation & Artifacts** | `scripts/geography/validate_ward_geography.py`, `docs/municipal-geography/data/kakinada_wards_draft.geojson`, `kakinada_wards.gpkg`, `kakinada_wards_validation_report.{json,md}` |
| **Supabase PostGIS & RLS** | `supabase/migrations/202612020015_geography_governance.sql`, `202612020016_seed_kakinada_66_ward_register.sql` |
| **Shared TypeScript Contracts** | `packages/shared-types/src/{statuses.ts,geography.ts}`, `packages/validation-schemas/src/geography.ts` |
| **Admin Portal Governance UI** | `apps/admin-web/src/modules/geography/{GeographyPages.tsx,WardBoundaryGovernancePanel.tsx}`, `apps/admin-web/src/modules/gis/GisControlRoomPage.tsx` |
| **Mobile Apps Awareness** | `apps/citizen-app/lib/features/reports/my_reports_screens.dart`, `apps/staff-app/lib/features/tasks/staff_task_screens.dart` |

## 3. Related Documentation

- [Sources & Provenance Registry](sources.md)
- [Ward Extraction Methodology](ward-extraction-methodology.md)
- [GIS Digitization & Validation](gis-digitization-and-validation.md)
- [Verification & Approval Workflow](verification-workflow.md)
- [Database Schema, RPCs & RLS](database-schema-and-rls.md)
- [Admin GIS Operations Guide](admin-gis-operations.md)
- [Known Gaps & Blockers](gaps-and-unknowns.md)
- [Testing & Quality Assurance](testing-and-qa.md)
