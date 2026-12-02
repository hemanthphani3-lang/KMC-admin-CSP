from fastapi.testclient import TestClient
from app.main import app

client = TestClient(app)


def test_health_reports_advisory_and_non_blocking():
    resp = client.get("/health")
    assert resp.status_code == 200
    body = resp.json()
    assert body["status"] == "ok"
    assert body["advisory_only"] is True
    assert body["core_workflow_dependency"] is False


def test_category_advice_returns_version_and_human_review_flag():
    resp = client.post(
        "/v1/advise/category",
        json={"description_text": "Stormwater drain clogged with silt and plastic"},
    )
    assert resp.status_code == 200
    body = resp.json()
    assert body["suggested_category_code"] == "DRAINAGE_BLOCK"
    assert body["advisory_only"] is True
    assert body["requires_human_review"] is True
    assert body["model_version"]
    assert body["predicted_at"]


def test_similarity_flags_exact_sha256_match_for_human_review():
    digest = "a" * 64
    resp = client.post(
        "/v1/advise/image-similarity",
        json={"sha256_a": digest, "sha256_b": digest},
    )
    assert resp.status_code == 200
    body = resp.json()
    assert body["exact_hash_match"] is True
    assert body["flagged_for_officer_review"] is True
    assert body["requires_human_review"] is True


def test_forecast_computes_deterministic_rolling_median_baseline():
    resp = client.post(
        "/v1/advise/hotspot-forecast",
        json={"ward_id": "SYNTH_W01", "historical_daily_counts": [2, 10, 4, 6, 8]},
    )
    assert resp.status_code == 200
    body = resp.json()
    assert body["forecast_next_day_count"] == 6.0
    assert body["advisory_only"] is True
