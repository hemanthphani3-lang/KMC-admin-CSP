from __future__ import annotations

from datetime import datetime, timezone
from typing import Literal
from fastapi import FastAPI
from pydantic import BaseModel, Field

MODEL_VERSION_BASELINE = "baseline-heuristic-v0.1.0"

app = FastAPI(
    title="KMC Clean City Advisory Intelligence API",
    version="0.1.0",
    description=(
        "Optional advisory-only research service. Never executes autonomous "
        "complaint rejections, duplicate deletions, or cleanup approvals."
    ),
)


class CategoryHintRequest(BaseModel):
    description_text: str = Field(default="", max_length=2000)
    image_width_px: int | None = Field(default=None, gt=0)
    image_height_px: int | None = Field(default=None, gt=0)


class CategoryHintResponse(BaseModel):
    suggested_category_code: str
    confidence: float = Field(ge=0.0, le=1.0)
    model_name: str
    model_version: str
    predicted_at: str
    advisory_only: Literal[True] = True
    requires_human_review: Literal[True] = True


class SimilarityRequest(BaseModel):
    sha256_a: str = Field(min_length=64, max_length=64)
    sha256_b: str = Field(min_length=64, max_length=64)
    perceptual_hash_a: str | None = None
    perceptual_hash_b: str | None = None


class SimilarityResponse(BaseModel):
    exact_hash_match: bool
    hamming_similarity: float = Field(ge=0.0, le=1.0)
    flagged_for_officer_review: bool
    model_name: str
    model_version: str
    predicted_at: str
    advisory_only: Literal[True] = True
    requires_human_review: Literal[True] = True


class VolumeForecastRequest(BaseModel):
    ward_id: str
    historical_daily_counts: list[int] = Field(min_length=1, max_length=365)


class VolumeForecastResponse(BaseModel):
    ward_id: str
    forecast_next_day_count: float = Field(ge=0.0)
    baseline_method: str
    model_name: str
    model_version: str
    predicted_at: str
    advisory_only: Literal[True] = True


def _hamming_similarity_hex(hex_a: str, hex_b: str) -> float:
    if len(hex_a) != len(hex_b) or not hex_a:
        return 0.0
    try:
        val_a = int(hex_a, 16)
        val_b = int(hex_b, 16)
    except ValueError:
        return 0.0
    xor_bits = (val_a ^ val_b).bit_count()
    total_bits = len(hex_a) * 4
    return round(1.0 - (xor_bits / total_bits), 4)


@app.get("/health")
def health() -> dict[str, object]:
    return {
        "status": "ok",
        "service": "intelligence-api",
        "advisory_only": True,
        "core_workflow_dependency": False,
        "timestamp": datetime.now(timezone.utc).isoformat(),
    }


@app.post("/v1/advise/category", response_model=CategoryHintResponse)
def advise_category(req: CategoryHintRequest) -> CategoryHintResponse:
    text = req.description_text.lower()
    if any(k in text for k in ("needle", "medical", "syringe", "hospital", "chemical", "bio")):
        code, conf = "BIOMEDICAL_HAZARD", 0.72
    elif any(k in text for k in ("drain", "canal", "silt", "culvert", "gutter")):
        code, conf = "DRAINAGE_BLOCK", 0.70
    elif any(k in text for k in ("rubble", "brick", "concrete", "debris", "demolition")):
        code, conf = "CONSTRUCTION_DEBRIS", 0.68
    elif any(k in text for k in ("carcass", "dead", "animal")):
        code, conf = "DEAD_ANIMAL", 0.75
    elif any(k in text for k in ("dump", "open plot", "vacant")):
        code, conf = "OPEN_DUMPING", 0.62
    else:
        code, conf = "HOUSEHOLD_OVERFLOW", 0.45

    return CategoryHintResponse(
        suggested_category_code=code,
        confidence=conf,
        model_name="kmc-keyword-baseline",
        model_version=MODEL_VERSION_BASELINE,
        predicted_at=datetime.now(timezone.utc).isoformat(),
    )


@app.post("/v1/advise/image-similarity", response_model=SimilarityResponse)
def advise_similarity(req: SimilarityRequest) -> SimilarityResponse:
    exact = req.sha256_a.lower() == req.sha256_b.lower()
    sim = 1.0 if exact else (
        _hamming_similarity_hex(req.perceptual_hash_a or "", req.perceptual_hash_b or "")
        if req.perceptual_hash_a and req.perceptual_hash_b
        else 0.0
    )
    return SimilarityResponse(
        exact_hash_match=exact,
        hamming_similarity=sim,
        flagged_for_officer_review=(exact or sim >= 0.90),
        model_name="kmc-hash-similarity",
        model_version=MODEL_VERSION_BASELINE,
        predicted_at=datetime.now(timezone.utc).isoformat(),
    )


@app.post("/v1/advise/hotspot-forecast", response_model=VolumeForecastResponse)
def advise_forecast(req: VolumeForecastRequest) -> VolumeForecastResponse:
    # 7-day rolling median baseline (deterministic non-ML benchmark)
    window = sorted(req.historical_daily_counts[-7:])
    mid = len(window) // 2
    if len(window) % 2 == 1:
        median = float(window[mid])
    else:
        median = (window[mid - 1] + window[mid]) / 2.0

    return VolumeForecastResponse(
        ward_id=req.ward_id,
        forecast_next_day_count=round(median, 2),
        baseline_method="7_day_rolling_median",
        model_name="kmc-rolling-median-baseline",
        model_version=MODEL_VERSION_BASELINE,
        predicted_at=datetime.now(timezone.utc).isoformat(),
    )
