# Admin Web GIS & Geography Operations Guide

## 1. Admin Navigation Entry Points

- **GIS Control Room (`/gis`):** Managed by `GisControlRoomPage` (`apps/admin-web/src/modules/gis/GisControlRoomPage.tsx`). Displays live header counters (`Mapped Polygons`, `Official Approved`, `Unavailable Geometry`), MapLibre GL JS complaint clusters/heatmaps, and ward polygon overlays colored strictly via `isOfficialBoundaryConfirmed(...)`:
  - Teal (`#0f766e` / `#0f4c5c`) for `municipally_approved` + `verified_official` + `is_authoritative = true`
  - Amber (`#d97706` / `#b45309`) for unconfirmed draft / review polygons
- **66-Ward Register & Boundary Governance (`/wards`):** Managed by `WardsManagementPage` and `WardBoundaryGovernancePanel` (`apps/admin-web/src/modules/geography/`).

## 2. Step-by-Step Boundary Onboarding Procedure

1. **Acquire Certified Source PDF / Shapefile:** Obtain the 21 October 2026 Andhra Pradesh Gazette ward delimitation notification or official KMC GIS shapefile.
2. **Register Source Provenance (Commissioner / Super Admin):** Click `Register New Official Source` on `/wards` to record title, authority, date, URL, and limitations into `geography_sources`.
3. **Prepare & Pre-Validate GeoJSON:** Upload a `.geojson` / `.json` polygon (WGS84 `EPSG:4326`) per ward in the Ward Inspector panel. Client-side validation (`extractAndValidateWardGeoJson`) checks JSON syntax, Geometry/Feature/FeatureCollection structure, closed coordinate rings, and Kakinada bounding box `[82.10..82.40, 16.85..17.12]` and displays an offline SVG shape preview.
4. **Submit Candidate Version (Officer / Commissioner / Super Admin):** Choose `Save as Draft` or `Submit for Review`. The RPC creates an immutable candidate version (`is_authoritative = false`) and logs any overlap warnings.
5. **Review & Official Approval (Commissioner / Super Admin Only):**
   - Advance `draft` -> `needs_review` (`Submit for Review`) -> `verified_against_source` (`Verify Against Source`).
   - Reject inaccurate shapes via `Reject` with mandatory explanatory notes (`>= 5` chars).
   - Once verified against official KMC schedules, click `Approve Officially` to promote `municipally_approved` & `is_authoritative = true`.
   - Use `Rollback to Version` on any `superseded` row if an earlier approved geometry must be restored.
6. **Export Working Dataset:** Use `Export GeoJSON` on `/wards` to download an RFC 7946 `kakinada_wards_export.geojson` bundle containing stored geometries and verification status properties.
