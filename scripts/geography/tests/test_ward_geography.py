from __future__ import annotations

import copy
from pathlib import Path

from scripts.geography.build_ward_register import write_register_files
from scripts.geography.validate_ward_geography import (
    DATA_DIR,
    generate_draft_artifacts_and_reports,
    validate_geojson_collection,
    validate_register_consistency,
)


def _poly(coords: list[tuple[float, float]]) -> dict:
    return {"type": "Polygon", "coordinates": [[list(pt) for pt in coords]]}


def test_register_generation_and_consistency(tmp_path: Path) -> None:
    write_register_files(tmp_path)
    res = validate_register_consistency(tmp_path)
    assert res["passed"] is True
    assert res["ward_count"] == 66
    assert res["unique_ward_numbers"] == 66
    assert res["continuous_1_to_66"] is True


def test_checked_in_draft_geojson_and_validation_reports() -> None:
    summary = generate_draft_artifacts_and_reports(DATA_DIR)
    assert summary["register_validation"]["passed"] is True
    assert summary["geometry_validation"]["geometry_checks_clean"] is True
    assert summary["geometry_validation"]["feature_count"] == 0
    assert summary["geometry_validation"]["missing_geometry_count"] == 66
    assert (DATA_DIR / "kakinada_wards.gpkg").exists()


def test_validator_rejects_bowtie_self_intersection_and_out_of_extent() -> None:
    bad_collection = {
        "type": "FeatureCollection",
        "features": [
            {
                "type": "Feature",
                "properties": {"ward_number": 1, "verification_status": "draft", "is_authoritative": False},
                # Bowtie self-intersection inside Kakinada
                "geometry": _poly([
                    (82.23, 16.97),
                    (82.24, 16.98),
                    (82.24, 16.97),
                    (82.23, 16.98),
                    (82.23, 16.97),
                ]),
            },
            {
                "type": "Feature",
                "properties": {"ward_number": 2, "verification_status": "draft", "is_authoritative": False},
                # Outside Kakinada extent (Vijayawada coordinates)
                "geometry": _poly([
                    (80.62, 16.50),
                    (80.64, 16.50),
                    (80.64, 16.52),
                    (80.62, 16.52),
                    (80.62, 16.50),
                ]),
            },
        ],
    }
    res = validate_geojson_collection(bad_collection, expected_ward_count=2)
    assert res["passed"] is False
    assert any("invalid geometry" in e for e in res["errors"])
    assert any("outside Kakinada extent" in e for e in res["errors"])


def test_validator_detects_overlap_duplicate_and_governance_mismatch() -> None:
    w1 = _poly([(82.22, 16.96), (82.24, 16.96), (82.24, 16.98), (82.22, 16.98), (82.22, 16.96)])
    overlap_w2 = _poly([(82.23, 16.96), (82.25, 16.96), (82.25, 16.98), (82.23, 16.98), (82.23, 16.96)])
    coll = {
        "type": "FeatureCollection",
        "features": [
            {
                "type": "Feature",
                "properties": {"ward_number": 1, "verification_status": "draft", "is_authoritative": True},
                "geometry": w1,
            },
            {
                "type": "Feature",
                "properties": {"ward_number": 2, "verification_status": "draft", "is_authoritative": False},
                "geometry": copy.deepcopy(w1),  # exact duplicate
            },
            {
                "type": "Feature",
                "properties": {"ward_number": 3, "verification_status": "draft", "is_authoritative": False},
                "geometry": overlap_w2,
            },
        ],
    }
    res = validate_geojson_collection(coll, expected_ward_count=3)
    assert res["passed"] is False
    assert len(res["duplicates"]) >= 1
    assert len(res["overlaps"]) >= 1
    assert any("governance violation" in e for e in res["errors"])


def test_validator_passes_clean_adjacent_polygons_and_flags_jurisdiction_gap() -> None:
    jurisdiction = _poly([(82.22, 16.96), (82.25, 16.96), (82.25, 16.98), (82.22, 16.98), (82.22, 16.96)])
    coll = {
        "type": "FeatureCollection",
        "features": [
            {
                "type": "Feature",
                "properties": {"ward_number": 1, "verification_status": "municipally_approved", "is_authoritative": True},
                "geometry": _poly([(82.22, 16.96), (82.23, 16.96), (82.23, 16.98), (82.22, 16.98), (82.22, 16.96)]),
            },
            {
                "type": "Feature",
                "properties": {"ward_number": 2, "verification_status": "municipally_approved", "is_authoritative": True},
                "geometry": _poly([(82.23, 16.96), (82.24, 16.96), (82.24, 16.98), (82.23, 16.98), (82.23, 16.96)]),
            },
        ],
    }
    res = validate_geojson_collection(coll, expected_ward_count=2, jurisdiction_geojson=jurisdiction)
    assert res["passed"] is True
    assert res["overlaps"] == []
    assert res["duplicates"] == []
    assert any(g["type"] == "uncovered_jurisdiction_area_m2" for g in res["gaps"])
