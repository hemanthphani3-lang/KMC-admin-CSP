# Gaps, Unknowns & Required Municipal Follow-Up

## 1. Current Verified Coverage vs Unknowns

| Metric | Current Count | Status |
| :--- | ---: | :--- |
| Continuous KMC Electoral Wards Confirmed | `66` (`1..66`) | Confirmed via APSEC Phase-II Vital Statistics (`12.11.2026`) & `G.O.Ms.No. 65` (`24.03.2026`). |
| Wards With Gazette Cardinal Schedule Text | `0 / 66` | Marked `"unknown"` (`researching`) due to AP e-Gazette portal WAF/connection barriers. |
| Wards With Verified Official Names / Localities / Adjoining Wards | `0 / 66` | Marked `"unknown"` to prevent fabrication. |
| Authoritative Official GIS Ward Polygons | `0 / 66` | Marked `geometry = NULL` / `missing_geometry = true` intentionally. |

## 2. Specific Technical & Access Blockers Observed

1. **AP e-Gazette Portals (`apegazette.ap.gov.in` & `apegazette.cgg.gov.in`):** Automated fetches encountered connection timeouts/refusals on `apegazette.ap.gov.in` and WAF `Request Rejected` HTML responses on `apegazette.cgg.gov.in`.
2. **APSEC Document Scope:** `APSEC_Vital_Statistics_Phase_II_23_ULBs_2026.pdf`, `APSEC_4_MCs_Notifications_2026.pdf`, and `APSEC_MAYOR_Reservation_2026.pdf` confirm 66 wards and mayoral reservation (`BC Women`) cleanly, but ward-wise street boundaries and reservation PDFs at guessed `/Uploads/Doc26/Res/MC_Kakinada.pdf` paths returned HTTP `404`.
3. **CDMA GIS Scope:** CDMA (`ulb_id = 69`) exposes Sachivalayam ward search UI without open 66-ward election polygons; `public/web/documents/ulb_gos` returned `0` documents.
4. **Live Database Deployment Prerequisite:** New Supabase SQL migrations (`202612020014_seed_reference_waste_categories.sql`, `202612020015_geography_governance.sql`, `202612020016_seed_kakinada_66_ward_register.sql`) must be applied to target project `puqkrrazzgkcgaedszds` before the live portal reflects all 66 `KMC_W01..KMC_W66` rows and reference waste categories.

## 3. Path to 100% Authoritative Coverage

1. Retrieve the signed **21 October 2026 Andhra Pradesh Gazette** Extraordinary delimitation notification (via e-Gazette browser session, KMC Revenue/Election wing, or Town Planning department) and KMC Town Planning GIS files (`.shp`/`.geojson`).
2. Extract ward names (`1..66`), North/South/East/West descriptions, street names, and TS numbers into `kakinada_ward_register.*` or Admin Web.
3. Convert official shapefiles to `EPSG:4326` (`GeoJSON`) and run `python scripts/geography/validate_ward_geography.py` to confirm zero self-intersections, zero unrecorded overlaps, and continuous coverage.
4. Ingest candidate ward polygons through Admin Web `/wards` and complete Commissioner `Approve Officially` sign-off.
