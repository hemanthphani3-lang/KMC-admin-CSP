# Supabase PostGIS Schema, RPCs & Row-Level Security

## 1. Migrations Overview

Backend geography governance is implemented exclusively on **Supabase PostgreSQL + PostGIS** (zero Firebase dependencies):
- [`202612020015_geography_governance.sql`](../../supabase/migrations/202612020015_geography_governance.sql) — Adds `public.boundary_verification_status`, `public.geography_sources`, `public.geography_approvals`, extends `wards` and `ward_boundary_versions`, tightens check constraints, configures RLS, and replaces/adds spatial RPCs.
- [`202612020016_seed_kakinada_66_ward_register.sql`](../../supabase/migrations/202612020016_seed_kakinada_66_ward_register.sql) — Idempotently seeds `3` verified source entries in `geography_sources` and `66` register slots (`KMC_W01..KMC_W66`) in `wards` with `boundary_geom = NULL`, `verification_status = 'researching'`, `boundary_status = 'unconfirmed'`, `is_authoritative = false`.

## 2. Schema Extensions & Provenance Tables

### `public.wards` Additions
- `ward_number INT` (unique where not null, `>= 1`)
- `official_name TEXT`, `description TEXT`, `north_boundary TEXT`, `south_boundary TEXT`, `east_boundary TEXT`, `west_boundary TEXT`
- `delimitation_version TEXT`, `source_id UUID REFERENCES public.geography_sources(id)`
- `verification_status public.boundary_verification_status NOT NULL DEFAULT 'not_started'`
- Constraint `chk_wards_authoritative_consistency` enforces `is_authoritative = false OR (boundary_status = 'verified_official' AND verification_status = 'municipally_approved' AND boundary_geom IS NOT NULL)`.

### `public.ward_boundary_versions` Additions
- `source_id`, `source_type`, `source_document`, `source_url`, `source_date`, `source_version`, `digitization_method`, `digitized_by`, `digitized_at`, `positional_accuracy`, `positional_accuracy_m`, `confidence_level`, `verification_status`, `is_authoritative`, `validation_report JSONB`, `reviewed_by`, `reviewed_at`, `approved_by`, `approved_at`.
- Constraint `chk_wbv_authoritative_approved` prevents premature authority on drafts.

### `public.geography_sources`
Stores verifiable source provenance (`source_name`, `publishing_authority`, `source_type`, `source_url`, `publication_date`, `downloaded_at`, `document_version`, `file_hash`, `is_official`, `limitations`, `notes`).

### `public.geography_approvals`
Append-only transition ledger (`ward_boundary_version_id`, `ward_id`, `action`, `previous_status`, `new_status`, `reviewer_id`, `reviewer_role`, `notes`, `validation_snapshot`, `created_at`), protected against mutation/deletion by `trg_geography_approvals_immutable`.

## 3. RPC Signatures & RLS Rules

- `public.get_gis_ward_geojson()` — Returns active wards with `ward_id`, `ward_code`, `ward_number`, `ward_name_en`, `official_name`, `description`, `boundary_status`, `verification_status`, `is_authoritative`, `geography_source`, `active_boundary_version_id`, `missing_geometry` (`boundary_geom IS NULL`), `boundary_geojson`, `centroid_lat`, `centroid_lng`.
- `public.lookup_ward_for_point(p_lat, p_lng)` — Returns `geography_confirmed = true` strictly for `municipally_approved` + `verified_official` + `is_authoritative` polygons.
- `public.submit_candidate_ward_boundary(...)` — Restricted to active `super_admin`, `commissioner`, `sanitation_officer` (`42501` otherwise). Runs PostGIS `ST_IsEmpty`, `GeometryType`, `ST_IsValid`, Kakinada extent bounds, `150 km²` area cap, and `100 m²` inter-ward overlap scan before inserting `draft` or `needs_review` with `is_authoritative = false`.
- `public.review_ward_boundary_version(p_version_id, p_action, p_notes)` — Gates `approved_official` and `rolled_back` exclusively to `super_admin` / `commissioner`. Requires `>= 5` character notes for `rejected`, clears non-authoritative `wards.boundary_geom` on rejection, and demotes displaced active versions to `superseded`.
- RLS on `geography_sources` permits `SELECT` for active users / citywide ops and `INSERT/UPDATE/DELETE` only for `super_admin` / `commissioner`. `geography_approvals` allows `SELECT` for operational roles (`super_admin`, `commissioner`, `sanitation_officer`, `ward_officer`, `supervisor`) with zero `UPDATE`/`DELETE`.
