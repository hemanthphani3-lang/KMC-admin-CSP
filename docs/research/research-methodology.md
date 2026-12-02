# Research Methodology & Optional Intelligence Service (`services/intelligence-api`)

> **Mandatory Architectural Guardrail**: Machine learning is strictly **optional** and **advisory**. Core citizen reporting, municipal verification, workforce dispatch, cleanup verification, and SLA tracking must function 100% deterministically even when `services/intelligence-api` is offline or undeployed.

## 1. Research Objectives

Within the KMC Clean City Community Service Project, Phase 7 explores decision-support models using Python (`FastAPI`, `PyTorch`, `MLflow` when experiment tracking begins):

1. **Waste Category Suggestion**: Assist citizens or triage officers with top-k waste category suggestions from submitted images (always human-confirmable).
2. **Perceptual / Visual Similarity Assist**: Surface candidate duplicate complaints or suspicious image reuse alongside PostGIS spatial proximity (`report_duplicates` candidate creation only — never automated deletion or rejection).
3. **Recurring Hotspot & Volume Forecasting**: Spatio-temporal aggregation per ward/grid cell to support proactive sanitation route planning.
4. **Cleanup Evidence Quality Assist**: Flag blurry, dark, or visually mismatched before/after frames as review hints for supervisors (never auto-approving or auto-rejecting cleanup).

## 2. Human-in-the-Loop & Governance Rules

- **No Autonomous Decisions**:
  - The intelligence service **never** calls `transition-complaint` to mark a report `rejected`, `duplicate`, or `resolved`.
  - Every model output stores `model_name`, `model_version`, `confidence_score`, `predicted_at`, and `review_outcome` (when a human accepts or overrides the suggestion).
- **Data Ethics & Representative Baselines**:
  - Never train or evaluate claims on fabricated synthetic photos presented as real municipal field performance.
  - Evaluate all models against simple non-ML baselines (e.g., rule-based `ST_DWithin` proximity for duplicates; historical 4-week rolling median for ward complaint volume).
  - Strip EXIF GPS/device PII before passing research datasets into model training pipelines, and honor `consent_records` / `data_subject_requests`.

## 3. Research Evaluation Protocol

1. **Dataset Provenance**: Document dataset source, capture conditions (daylight/night, low-end camera compression), class balance, and split strategy (strict temporal + ward-disjoint splits to prevent spatial leakage).
2. **Metrics by Task**:
   - *Category Suggestion*: Macro-F1, Top-1/Top-2 accuracy, calibration error (ECE), and per-class confusion matrix.
   - *Similarity / Reuse Detection*: Precision@K, Recall at fixed false-positive rate (`<= 1%`), inference latency on CPU container.
   - *Volume Forecasting*: MAE and sMAPE against seasonal naive / rolling median baselines.
3. **Fallback & Circuit Breaker**:
   - Edge Functions invoking `intelligence-api` enforce strict connect/read timeouts (`<= 1500ms`) and open a circuit breaker on consecutive errors without failing the parent user workflow.
