# GIS Digitization, Coordinate Reference Systems & Quality Assurance

## 1. Coordinate Reference Systems & Geometry Policy

- **Storage & Delivery CRS:** WGS 84 geographic coordinates (`EPSG:4326` / `urn:ogc:def:crs:OGC:1.3:CRS84`), matching Supabase PostGIS `geometry(MultiPolygon, 4326)` and MapLibre GL JS GeoJSON layers.
- **Metric QA Projection:** Projected to **UTM Zone 44N (`EPSG:32644`)** via `pyproj.Transformer` for metric area checks, sliver detection, and overlap tolerances (and `::geography` in PostGIS RPCs).
- **Unavailable Geometry Rule:** Per prompt and governance constraints, missing ward boundaries are omitted from `features[]` (`features: []`, `geometry = NULL` in PostgreSQL) rather than fabricated. `kakinada_wards_draft.geojson` contains `0` polygons and explicitly documents why `66` wards are unavailable.

## 2. Automated Python Validation Pipeline

[`scripts/geography/validate_ward_geography.py`](../../scripts/geography/validate_ward_geography.py) runs automated validation on both GeoJSON candidates and the generated GeoPackage (`docs/municipal-geography/data/kakinada_wards.gpkg`, context layer `kmc_qa_extent_context`):

1. **Per-Feature Checks (`validate_geojson_collection`):**
   - Non-empty geometry of type `Polygon` or `MultiPolygon`
   - Topological validity (`shapely.Geometry.is_valid`, rejecting bowtie self-intersections)
   - Unique integer `ward_number` identifier
   - Plausible Kakinada geographic envelope (`KAKINADA_EXTENT_WGS84`: lon `[82.15..82.35]`, lat `[16.88..17.08]`, anchored on CDMA ULB `69` centroid `(16.98904, 82.24747)`)
   - Maximum plausible single-ward area cap (`MAX_REASONABLE_WARD_AREA_M2 = 150 km²` in UTM 44N, blocking state/district-scale leaks)
   - Minimum non-sliver area warning (`MIN_NON_SLIVER_AREA_M2 = 5,000 m²` = 0.5 ha)
   - Governance consistency rule: fails immediately if `verification_status != 'municipally_approved'` while `is_authoritative == True`
2. **Cross-Ward Checks:**
   - Exact duplicate geometry detection
   - Pairwise intersection overlap detection beyond snapping tolerance (`OVERLAP_TOLERANCE_M2 = 100 m²`), reporting overlaps verbatim without mutating geometry
   - Municipal jurisdiction coverage & uncovered gap area calculation when a municipal boundary polygon is supplied
   - Completeness count across all `66` expected wards (`missing_geometry_count = 66` currently reported)

## 3. Client & Database Validation Parity

Candidate boundaries uploaded through Admin Web are pre-validated in the browser via [`extractAndValidateWardGeoJson`](../../packages/validation-schemas/src/geography.ts) (enforcing closed rings, >=4 vertices, Polygon/MultiPolygon type, and Kakinada WGS84 bounds `[82.10..82.40, 16.85..17.12]`) and re-validated server-side inside PostGIS `public.submit_candidate_ward_boundary()` (`ST_IsValid`, `ST_IsEmpty`, `GeometryType`, `ST_Area`, and pairwise overlap JSONB logging).
