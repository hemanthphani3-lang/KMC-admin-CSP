# 66-Ward Delimitation Extraction Methodology

## 1. Script & Generated Register Artifacts

The deterministic register builder [`scripts/geography/build_ward_register.py`](../../scripts/geography/build_ward_register.py) generates three synchronized register files plus an audit report under `docs/municipal-geography/data/`:

- `kakinada_ward_register.json` — Structured JSON document with collection metadata and an array of 66 continuous ward records (`ward_number` 1..66, `ward_code` `KMC_W01..KMC_W66`).
- `kakinada_ward_register.csv` — Tabular UTF-8 CSV mirror with identical columns and ordering.
- `kakinada_ward_register.md` — Human-readable Markdown ledger of all 66 wards.
- `kakinada_ward_extraction_report.md` — Completeness and ambiguity summary.

## 2. Schema & Field Integrity Rules

Each register record explicitly tracks:
- `ward_number` (`1` through `66`) and `ward_code` (`KMC_W01` through `KMC_W66`)
- `official_ward_name` (`"unknown"` until Gazette PDF schedule extraction)
- `delimitation_block_number` (`"unknown"`)
- `boundary_description`, `north_boundary`, `south_boundary`, `east_boundary`, `west_boundary` (`"unknown"`)
- `streets_and_roads`, `landmarks`, `survey_numbers`, `localities`, `adjoining_wards` (`"unknown"`)
- `source_document`, `source_page`, `source_section` (traceable directly to `APSEC_Vital_Statistics_Phase_II_23_ULBs_2026.pdf`, Page 4, Table I Sl. No. 2 and Notification `1490/SEC-F1/2026-1`)
- `extraction_confidence` (`"ward_existence_verified_boundary_unknown"`)
- `verification_status` (`"researching"`)
- `geometry_available` (`false`)

## 3. Completeness & Anti-Fabrication Guarantees

`validate_register_consistency()` in `scripts/geography/validate_ward_geography.py` verifies:
- Exactly `66` unique `ward_number` values continuous across `1..66`
- Zero duplicates and 100% parity between `.json`, `.csv`, and `.md`
- Non-empty traceable `source_document` on every record

When the 21 October 2026 Andhra Pradesh Gazette delimitation schedule PDF is obtained by an administrator, Gazette schedule text should be transcribed verbatim alongside normalized cardinal boundaries before any polygon digitization begins.
