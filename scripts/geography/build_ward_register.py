#!/usr/bin/env python3
"""Build source-traceable 66-ward register for Kakinada Municipal Corporation (KMC).

Strictly distinguishes confirmed electoral structure (66 wards under G.O.Ms.No. 65
dated 24.03.2026 and APSEC Notification 1490/SEC-F1/2026 dated 12.11.2026) from
unretrieved official ward boundary schedules (referenced 21 October 2026 AP Gazette).
Never fabricates ward names, boundary descriptions, localities, or adjoining wards.
"""

from __future__ import annotations

import csv
import json
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[2]
DATA_DIR = REPO_ROOT / "docs" / "municipal-geography" / "data"

WARDS_WITH_EMS_CANDIDATES_21NOV = {
    1, 2, 3, 8, 9, 10, 11, 20, 21, 22, 23, 28, 29, 30, 31, 35, 36, 37, 38,
    39, 40, 41, 43, 50, 51, 56, 57, 58, 59, 60, 61, 62, 63, 64, 65, 66,
}


def build_register_records() -> list[dict[str, Any]]:
    records: list[dict[str, Any]] = []
    for ward_num in range(1, 67):
        ems_status = (
            "APSEC EMS Form-XI candidate list observed (21 Nov 2026 snapshot)"
            if ward_num in WARDS_WITH_EMS_CANDIDATES_21NOV
            else "APSEC EMS Form-XI candidate list empty on 21 Nov 2026 snapshot"
        )
        records.append(
            {
                "ward_number": ward_num,
                "ward_code": f"KMC_W{ward_num:02d}",
                "official_ward_name": "unknown",
                "delimitation_block_number": "unknown",
                "boundary_description": "unknown",
                "north_boundary": "unknown",
                "south_boundary": "unknown",
                "east_boundary": "unknown",
                "west_boundary": "unknown",
                "streets_and_roads": "unknown",
                "landmarks": "unknown",
                "survey_numbers": "unknown",
                "localities": "unknown",
                "adjoining_wards": "unknown",
                "source_document": (
                    "APSEC Vital Statistics Phase-II 23 ULBs (2026) & Notification "
                    "1490/SEC-F1/2026-1 (12.11.2026); AP Gazette boundary schedule "
                    "(referenced 21.10.2026) not retrievable from apegazette.cgg.gov.in / "
                    "apegazette.ap.gov.in during automated verification"
                ),
                "source_page": "Page 4, Table I Sl. No. 2 (66 Wards confirmed); Schedule PDF unretrieved",
                "source_section": f"I. Municipal Corporations - Kakinada - Ward {ward_num}",
                "extraction_confidence": "ward_existence_verified_boundary_unknown",
                "verification_status": "researching",
                "geometry_available": False,
                "notes": (
                    f"Electoral ward {ward_num} of 66 verified under Phase-II ULB statistics "
                    f"(Mayor reserved BC Women per G.O.Ms.No.252, 12.10.2026; legal basis "
                    f"G.O.Ms.No.65, 24.03.2026). {ems_status}. Cardinal boundaries and "
                    f"Gazette schedule text remain unknown pending official Gazette PDF upload."
                ),
            }
        )
    return records


def write_register_files(out_dir: Path = DATA_DIR) -> dict[str, Path]:
    out_dir.mkdir(parents=True, exist_ok=True)
    records = build_register_records()
    generated_at = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

    json_path = out_dir / "kakinada_ward_register.json"
    csv_path = out_dir / "kakinada_ward_register.csv"
    md_path = out_dir / "kakinada_ward_register.md"
    report_path = out_dir / "kakinada_ward_extraction_report.md"

    payload = {
        "metadata": {
            "municipality": "Kakinada Municipal Corporation (KMC)",
            "district": "Kakinada",
            "state": "Andhra Pradesh",
            "expected_ward_count": 66,
            "extracted_record_count": len(records),
            "wards_with_verified_boundary_descriptions": 0,
            "wards_with_unknown_boundary_descriptions": len(records),
            "statutory_authority": "G.O.Ms.No. 65 (MA&UD Dept, 24.03.2026); APSEC Notification 1490/SEC-F1/2026 (12.11.2026)",
            "referenced_gazette_date": "2026-10-21",
            "generated_at_utc": generated_at,
            "integrity_policy": (
                "No boundary descriptions, official ward names, localities, or adjoining "
                "wards have been fabricated. Fields without direct primary Gazette evidence "
                "are explicitly recorded as 'unknown'."
            ),
        },
        "wards": records,
    }
    json_path.write_text(json.dumps(payload, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")

    fieldnames = list(records[0].keys())
    with csv_path.open("w", newline="", encoding="utf-8") as fh:
        writer = csv.DictWriter(fh, fieldnames=fieldnames)
        writer.writeheader()
        writer.writerows(records)

    md_lines = [
        "# Kakinada Municipal Corporation — 66-Ward Delimitation Register (2026)",
        "",
        f"- **Generated (UTC):** `{generated_at}`",
        "- **Confirmed Ward Count:** `66` (Wards `1` through `66`, verified in `APSEC_Vital_Statistics_Phase_II_23_ULBs_2026.pdf`, Page 4)",
        "- **Legal Framework:** `G.O.Ms.No. 65`, MA&UD Dept., Govt. of Andhra Pradesh (`24.03.2026`) amending *AP Municipal Corporations (Fixation of Strength of Elected Members) Rules, 2005* (`3,00,000–4,00,000` population slab -> `66` wards)",
        "- **Referenced Delimitation Gazette:** `21 October 2026` (WAF-blocked / unreachable from automated fetch; boundary text preserved as `unknown` pending manual official upload)",
        "",
        "| Ward # | Ward Code | Official Name | Boundary Description | Localities | Verification Status | Geometry Available | Source Reference |",
        "| :---: | :--- | :--- | :--- | :--- | :--- | :---: | :--- |",
    ]
    for r in records:
        md_lines.append(
            f"| {r['ward_number']} | `{r['ward_code']}` | {r['official_ward_name']} | "
            f"{r['boundary_description']} | {r['localities']} | `{r['verification_status']}` | "
            f"{'Yes' if r['geometry_available'] else 'No'} | {r['source_page']} |"
        )
    md_path.write_text("\n".join(md_lines) + "\n", encoding="utf-8")

    report_lines = [
        "# Kakinada 66-Ward Delimitation Extraction & Gap Report",
        "",
        f"- **Audit Timestamp (UTC):** `{generated_at}`",
        "- **Unique Ward Numbers Present:** `66` (`1..66`, continuous, `0` duplicates)",
        "- **Wards With Complete Cardinal Gazette Boundaries:** `0 / 66`",
        "- **Wards Flagged `unknown` / `researching`:** `66 / 66`",
        "",
        "## Why Boundary Descriptions & Polygons Are Marked `unknown`",
        "",
        "1. **AP e-Gazette Portal Access Barriers:** Direct automated queries to `https://apegazette.cgg.gov.in/` returned an HTTP `Request Rejected` Web Application Firewall (WAF) block, and `https://apegazette.ap.gov.in/` timed out / refused connection.",
        "2. **APSEC Portal Scope:** Live official PDFs retrieved from `https://sec.ap.gov.in/` (`APSEC_Vital_Statistics_Phase_II_23_ULBs_2026.pdf` and `APSEC_4_MCs_Notifications_2026.pdf`) legally confirm **66 continuous wards** in Kakinada Municipal Corporation and direct election rules for 2026, but do not contain the ward-by-ward boundary schedule (North/South/East/West street/TS descriptions) or a shapefile/GeoJSON. `/Uploads/Doc26/Res/MC_Kakinada.pdf` returned HTTP `404`.",
        "3. **CDMA & OSM Scope:** CDMA (`https://kakinada.cdma.ap.gov.in/`, `ulb_id = 69`) exposes a Sachivalayam search interface rather than the 2026 66-ward election delimitation GIS dataset; `public/web/documents/ulb_gos` returned `0` GOs for Kakinada (`ulb_id = 69`). OpenStreetMap contains only select landmark/locality points and explicitly showed homonymous rural settlements outside city bounds, so OSM cannot be used to fabricate ward polygons.",
        "4. **Historical 50-Ward Data Rejected as Direct Substitute:** Pre-2026 sources (e.g., 2016 50-division structure) cannot be mapped 1:1 onto the new 66-ward layout.",
        "",
        "## Required Next Step for Municipal Administrators",
        "",
        "Upload the certified **21 October 2026 Andhra Pradesh Gazette** ward delimitation PDF (and/or KMC Town Planning Shapefile/GeoJSON) in the Admin Portal **Wards & Boundaries -> Geography Governance** console to transition wards `KMC_W01..KMC_W66` from `researching` -> `draft` -> `verified_against_source` -> `municipally_approved`.",
    ]
    report_path.write_text("\n".join(report_lines) + "\n", encoding="utf-8")

    return {
        "json": json_path,
        "csv": csv_path,
        "md": md_path,
        "report": report_path,
    }


if __name__ == "__main__":
    paths = write_register_files()
    for k, v in paths.items():
        print(f"Wrote {k}: {v}")
