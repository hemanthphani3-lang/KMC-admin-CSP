# Boundary Verification, Governance & Approval Workflow

## 1. Eight-State Verification Lifecycle

Both PostgreSQL (`public.boundary_verification_status`) and TypeScript (`BOUNDARY_VERIFICATION_STATUSES` in `@kmc/shared-types`) enforce an eight-state progression:

| Status | Meaning | Trusted for Routing (`geography_confirmed`) |
| :--- | :--- | :--- |
| `not_started` | Initial placeholder with no source or geometry work started | `false` |
| `researching` | Official existence verified (`KMC_W01..KMC_W66`); awaiting Gazette boundaries / polygons | `false` |
| `draft` | Candidate GeoJSON geometry uploaded by officer (`submit_candidate_ward_boundary`) | `false` |
| `needs_review` | Candidate geometry queued for technical source verification | `false` |
| `verified_against_source` | Officer verified polygon alignment against reference Gazette/map source | `false` |
| `municipally_approved` | Formally approved by `commissioner` or `super_admin` (`is_authoritative = true`) | `true` (when `boundary_status = 'verified_official'`) |
| `rejected` | Candidate rejected with mandatory audit notes (`>= 5` chars); non-authoritative ward geometry cleared | `false` |
| `superseded` | Previous approved or candidate version displaced by a newly approved or rolled-back version | `false` |

## 2. Database Check Constraints & Strict Classification Gate

1. `chk_wards_authoritative_consistency` on `public.wards` and `chk_wbv_authoritative_approved` on `public.ward_boundary_versions` make it impossible at the SQL engine level for `is_authoritative = true` to coexist with unapproved statuses or `NULL` geometry.
2. `public.lookup_ward_for_point(p_lat, p_lng)` sets `geography_confirmed = true` **only** when the matched polygon satisfies all three predicates:
   - `w.is_authoritative = true`
   - `w.boundary_status = 'verified_official'`
   - `w.verification_status = 'municipally_approved'`
3. Every draft submission, source verification, rejection, approval, and rollback appends an immutable row to `public.geography_approvals` protected by `trg_geography_approvals_immutable`.

## 3. Role Separation Matrix

- **Citizens & Field Staff (`citizen`, `sanitation_worker`, `supervisor`):** Read-only view of confirmed vs unconfirmed classification labels; rejected (`SQLSTATE 42501`) from candidate upload or approval RPCs.
- **Ward Officer (`ward_officer`):** Read-only inspector access in Admin Web; cannot upload candidate polygons or approve official boundaries.
- **Sanitation Officer (`sanitation_officer`):** Can upload GeoJSON candidate polygons (`draft` / `needs_review`), mark `verified_against_source`, or reject invalid drafts; blocked (`42501`) from official approval or rollback.
- **Commissioner / Super Admin (`commissioner`, `super_admin`):** Full candidate, source-registry, official approval (`approved_official`), and rollback (`rolled_back`) authority.
