import React, { useMemo, useState } from "react";
import { useMutation } from "@tanstack/react-query";
import {
  BOUNDARY_CONFIDENCE_LEVELS,
  GEOGRAPHY_SOURCE_TYPES,
  isOfficialBoundaryConfirmed,
  type BoundaryVerificationStatus,
} from "@kmc/shared-types";
import {
  extractAndValidateWardGeoJson,
  reviewWardBoundarySchema,
  submitCandidateWardBoundarySchema,
  type WardBoundaryGeoJsonGeometry,
} from "@kmc/validation-schemas";
import type {
  GeographyApprovalRow,
  GeographySourceRow,
  WardBoundaryVersionRow,
  WardRecordRow,
} from "@/lib/queries";
import { getSupabaseClient } from "@/lib/supabase";
import { formatDateTime } from "@/lib/utils";
import {
  Alert,
  Badge,
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  Input,
  Select,
  Textarea,
} from "@/components/ui/primitives";

export function verificationBadgeStyle(status: BoundaryVerificationStatus): string {
  switch (status) {
    case "municipally_approved":
      return "border-emerald-300 bg-emerald-50 text-emerald-900";
    case "verified_against_source":
      return "border-sky-300 bg-sky-50 text-sky-900";
    case "needs_review":
    case "draft":
      return "border-amber-300 bg-amber-50 text-amber-900";
    case "rejected":
      return "border-rose-300 bg-rose-50 text-rose-900";
    default:
      return "border-slate-300 bg-slate-100 text-slate-700";
  }
}

function PolygonPreviewSvg({
  geometry,
  isApproved,
}: {
  geometry: WardBoundaryGeoJsonGeometry | null;
  isApproved: boolean;
}) {
  const paths = useMemo(() => {
    if (!geometry) return [];
    const polygons =
      geometry.type === "Polygon" ? [geometry.coordinates] : geometry.coordinates;
    const allPoints: [number, number][] = [];
    for (const poly of polygons) {
      for (const ring of poly) {
        for (const pt of ring) {
          allPoints.push(pt);
        }
      }
    }
    if (allPoints.length === 0) return [];
    const lngs = allPoints.map((p) => p[0]);
    const lats = allPoints.map((p) => p[1]);
    const minX = Math.min(...lngs);
    const maxX = Math.max(...lngs);
    const minY = Math.min(...lats);
    const maxY = Math.max(...lats);
    const spanX = Math.max(maxX - minX, 0.0001);
    const spanY = Math.max(maxY - minY, 0.0001);
    const size = 180;
    const pad = 14;
    const drawSize = size - pad * 2;
    const scale = Math.min(drawSize / spanX, drawSize / spanY);
    const offsetX = pad + (drawSize - spanX * scale) / 2;
    const offsetY = pad + (drawSize - spanY * scale) / 2;

    return polygons.map((poly) =>
      poly
        .map((ring) =>
          ring
            .map(([lng, lat], idx) => {
              const x = offsetX + (lng - minX) * scale;
              const y = size - (offsetY + (lat - minY) * scale);
              return `${idx === 0 ? "M" : "L"}${x.toFixed(1)},${y.toFixed(1)}`;
            })
            .join(" ") + " Z"
        )
        .join(" ")
    );
  }, [geometry]);

  if (!geometry || paths.length === 0) {
    return (
      <div className="flex h-[180px] w-full items-center justify-center rounded border border-dashed border-slate-300 bg-slate-50 px-4 text-center text-xs text-slate-500">
        No ward polygon geometry stored yet. Upload verified GeoJSON to inspect shape.
      </div>
    );
  }

  const stroke = isApproved ? "#0f766e" : "#b45309";
  const fill = isApproved ? "rgba(15, 118, 110, 0.2)" : "rgba(217, 119, 6, 0.2)";

  return (
    <svg
      viewBox="0 0 180 180"
      aria-label="Ward polygon geometry preview"
      className="h-[180px] w-full rounded border border-slate-200 bg-slate-50"
    >
      {paths.map((d, idx) => (
        <path
          key={idx}
          d={d}
          fill={fill}
          stroke={stroke}
          strokeWidth={2}
          strokeDasharray={isApproved ? undefined : "4 3"}
        />
      ))}
    </svg>
  );
}

export function WardBoundaryGovernancePanel({
  ward,
  existingGeometry,
  sources,
  versions,
  approvals,
  canEditGeography,
  canApproveOfficial,
  onSuccess,
}: {
  ward: WardRecordRow;
  existingGeometry: WardBoundaryGeoJsonGeometry | null;
  sources: GeographySourceRow[];
  versions: WardBoundaryVersionRow[];
  approvals: GeographyApprovalRow[];
  canEditGeography: boolean;
  canApproveOfficial: boolean;
  onSuccess: () => void;
}) {
  const [rawGeoJson, setRawGeoJson] = useState("");
  const [sourceType, setSourceType] = useState<string>("gazette_notification");
  const [sourceId, setSourceId] = useState<string>(ward.source_id ?? "");
  const [sourceDocument, setSourceDocument] = useState<string>(
    "AP Gazette 21 Oct 2026 Ward Delimitation Schedule"
  );
  const [sourceUrl, setSourceUrl] = useState<string>("");
  const [sourceDate, setSourceDate] = useState<string>("2026-10-21");
  const [digitizationMethod, setDigitizationMethod] = useState<string>(
    "qgis_manual_gazette_trace"
  );
  const [confidenceLevel, setConfidenceLevel] = useState<string>("low");
  const [positionalAccuracyM, setPositionalAccuracyM] = useState<string>("");
  const [candidateNotes, setCandidateNotes] = useState<string>("");
  const [reviewNotes, setReviewNotes] = useState<string>("");
  const [feedback, setFeedback] = useState<{
    type: "success" | "error";
    text: string;
  } | null>(null);

  const preflight = useMemo(() => {
    if (!rawGeoJson.trim()) return null;
    try {
      const parsed = JSON.parse(rawGeoJson);
      return extractAndValidateWardGeoJson(parsed);
    } catch (err) {
      return {
        ok: false,
        geometry: null,
        errors: [
          `Invalid JSON syntax: ${err instanceof Error ? err.message : "parse error"}`,
        ],
        warnings: [],
        bbox: null,
        vertexCount: 0,
      };
    }
  }, [rawGeoJson]);

  const submitCandidateMutation = useMutation({
    mutationFn: async (submitForReview: boolean) => {
      if (!preflight?.ok || !preflight.geometry) {
        throw new Error(
          preflight?.errors.join(" ") || "Valid WGS84 GeoJSON geometry is required."
        );
      }
      const parsedPayload = submitCandidateWardBoundarySchema.safeParse({
        wardId: ward.id,
        geojson: preflight.geometry,
        sourceType,
        sourceDocument,
        sourceUrl: sourceUrl.trim() || undefined,
        sourceDate: sourceDate.trim() || undefined,
        digitizationMethod,
        positionalAccuracyM: positionalAccuracyM.trim()
          ? Number(positionalAccuracyM)
          : undefined,
        confidenceLevel,
        notes: candidateNotes.trim() || undefined,
        sourceId: sourceId.trim() || undefined,
        submitForReview,
      });
      if (!parsedPayload.success) {
        throw new Error(
          parsedPayload.error.issues.map((i) => i.message).join(" ")
        );
      }
      const val = parsedPayload.data;
      const { error } = await getSupabaseClient().rpc(
        "submit_candidate_ward_boundary",
        {
          p_ward_id: val.wardId,
          p_geojson: val.geojson,
          p_source_type: val.sourceType,
          p_source_document: val.sourceDocument,
          p_source_url: val.sourceUrl ?? null,
          p_source_date: val.sourceDate ?? null,
          p_digitization_method: val.digitizationMethod,
          p_positional_accuracy_m: val.positionalAccuracyM ?? null,
          p_confidence_level: val.confidenceLevel,
          p_notes: val.notes ?? null,
          p_source_id: val.sourceId ?? null,
          p_submit_for_review: val.submitForReview,
        }
      );
      if (error) throw new Error(error.message);
    },
    onSuccess: (_data, submitForReview) => {
      setFeedback({
        type: "success",
        text: submitForReview
          ? `Candidate geometry saved for ${ward.ward_code} and submitted for review (not yet authoritative).`
          : `Candidate geometry saved as draft for ${ward.ward_code} (not yet authoritative).`,
      });
      setRawGeoJson("");
      setCandidateNotes("");
      onSuccess();
    },
    onError: (err) => {
      setFeedback({
        type: "error",
        text: err instanceof Error ? err.message : "Failed to save candidate geometry.",
      });
    },
  });

  const reviewMutation = useMutation({
    mutationFn: async (params: { versionId: string; action: string }) => {
      const checked = reviewWardBoundarySchema.safeParse({
        versionId: params.versionId,
        action: params.action,
        notes: reviewNotes.trim() || undefined,
      });
      if (!checked.success) {
        throw new Error(checked.error.issues.map((i) => i.message).join(" "));
      }
      const { error } = await getSupabaseClient().rpc(
        "review_ward_boundary_version",
        {
          p_version_id: checked.data.versionId,
          p_action: checked.data.action,
          p_notes: checked.data.notes ?? null,
        }
      );
      if (error) throw new Error(error.message);
    },
    onSuccess: (_d, params) => {
      setFeedback({
        type: "success",
        text: `Governance transition '${params.action}' recorded in immutable audit log.`,
      });
      setReviewNotes("");
      onSuccess();
    },
    onError: (err) => {
      setFeedback({
        type: "error",
        text: err instanceof Error ? err.message : "Failed to apply governance review.",
      });
    },
  });

  const isConfirmed = isOfficialBoundaryConfirmed(
    ward.verification_status,
    ward.boundary_status,
    ward.is_authoritative
  );

  const previewGeometry = preflight?.geometry ?? existingGeometry;

  const handleFileUpload = async (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0];
    if (!file) return;
    const text = await file.text();
    setRawGeoJson(text);
  };

  return (
    <div className="space-y-4">
      {feedback && (
        <Alert variant={feedback.type === "error" ? "error" : "success"}>
          {feedback.text}
        </Alert>
      )}

      <Card>
        <CardHeader className="flex flex-wrap items-center justify-between gap-2">
          <div>
            <CardTitle>
              Ward {ward.ward_number ?? "-"} Inspector — {ward.ward_code}
            </CardTitle>
            <p className="mt-1 text-xs text-slate-600">
              Official Name:{" "}
              <span className="font-medium text-slate-900">
                {ward.official_name ?? "unknown (pending Gazette extraction)"}
              </span>
            </p>
          </div>
          <div className="flex flex-wrap items-center gap-2">
            <Badge className={verificationBadgeStyle(ward.verification_status)}>
              {ward.verification_status}
            </Badge>
            <Badge
              className={
                isConfirmed
                  ? "border-emerald-300 bg-emerald-50 text-emerald-900"
                  : "border-amber-300 bg-amber-50 text-amber-900"
              }
            >
              {isConfirmed ? "Officially Approved" : "Unconfirmed Boundary"}
            </Badge>
          </div>
        </CardHeader>
        <CardContent className="grid gap-4 lg:grid-cols-3">
          <div className="space-y-2 text-xs text-slate-700 lg:col-span-2">
            <p>
              <span className="font-semibold text-slate-900">Gazette Schedule Text:</span>{" "}
              {ward.description ?? "unknown — Gazette PDF pending acquisition"}
            </p>
            <div className="grid gap-2 sm:grid-cols-2">
              <div className="rounded border border-slate-200 bg-slate-50 p-2">
                <span className="font-semibold">North:</span>{" "}
                {ward.north_boundary ?? "unknown"}
              </div>
              <div className="rounded border border-slate-200 bg-slate-50 p-2">
                <span className="font-semibold">South:</span>{" "}
                {ward.south_boundary ?? "unknown"}
              </div>
              <div className="rounded border border-slate-200 bg-slate-50 p-2">
                <span className="font-semibold">East:</span>{" "}
                {ward.east_boundary ?? "unknown"}
              </div>
              <div className="rounded border border-slate-200 bg-slate-50 p-2">
                <span className="font-semibold">West:</span>{" "}
                {ward.west_boundary ?? "unknown"}
              </div>
            </div>
            <p className="text-[11px] text-slate-500">
              Delimitation Version: {ward.delimitation_version ?? "2026-66-wards"} · Primary
              Source Note: {ward.geography_source}
            </p>
          </div>
          <div>
            <p className="mb-1 text-[11px] font-semibold uppercase tracking-wide text-slate-600">
              {preflight?.geometry
                ? "Uploaded Candidate Preview (Unsaved)"
                : "Current Stored Geometry"}
            </p>
            <PolygonPreviewSvg
              geometry={previewGeometry}
              isApproved={!preflight?.geometry && isConfirmed}
            />
          </div>
        </CardContent>
      </Card>

      <Card>
        <CardHeader>
          <CardTitle>Upload Candidate Ward Polygon (GeoJSON WGS84 / EPSG:4326)</CardTitle>
        </CardHeader>
        <CardContent className="space-y-3">
          {!canEditGeography ? (
            <Alert variant="info">
              Your role is read-only for ward boundary ingestion. Only{" "}
              <code>sanitation_officer</code>, <code>commissioner</code>, or{" "}
              <code>super_admin</code> can upload candidate polygons.
            </Alert>
          ) : (
            <>
              <div className="flex flex-wrap items-center justify-between gap-2 text-xs text-slate-600">
                <span>
                  Accepts RFC 7946 Polygon/MultiPolygon Geometry, Feature, or single-feature
                  FeatureCollection inside Kakinada WGS84 extent.
                </span>
                <label className="cursor-pointer rounded border border-slate-300 bg-white px-2.5 py-1 text-xs font-medium text-slate-800 hover:bg-slate-50">
                  Load .geojson File
                  <input
                    type="file"
                    accept=".geojson,.json,application/geo+json,application/json"
                    onChange={handleFileUpload}
                    className="sr-only"
                  />
                </label>
              </div>
              <Textarea
                aria-label="GeoJSON polygon payload"
                rows={4}
                placeholder='{"type":"Polygon","coordinates":[[[82.23,16.95],[82.24,16.95],[82.24,16.96],[82.23,16.96],[82.23,16.95]]]}'
                value={rawGeoJson}
                onChange={(e) => setRawGeoJson(e.target.value)}
              />
              {preflight && (
                <Alert
                  variant={preflight.ok ? "info" : "error"}
                  title={
                    preflight.ok
                      ? "Pre-flight Geometry Validation Passed"
                      : "Pre-flight Geometry Validation Failed"
                  }
                >
                  {preflight.ok ? (
                    <div className="text-xs">
                      Type: <code>{preflight.geometry?.type}</code> · Vertices:{" "}
                      {preflight.vertexCount} · BBox:{" "}
                      <code>[{preflight.bbox?.map((n) => n.toFixed(4)).join(", ")}]</code>
                      {preflight.warnings.length > 0 && (
                        <p className="mt-1 text-amber-800">
                          Warnings: {preflight.warnings.join(" ")}
                        </p>
                      )}
                    </div>
                  ) : (
                    <ul className="list-disc pl-4 text-xs">
                      {preflight.errors.map((err, i) => (
                        <li key={i}>{err}</li>
                      ))}
                    </ul>
                  )}
                </Alert>
              )}

              <div className="grid gap-3 md:grid-cols-3">
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">
                    Source Type
                  </label>
                  <Select
                    aria-label="Boundary source type"
                    value={sourceType}
                    onChange={(e) => setSourceType(e.target.value)}
                  >
                    {GEOGRAPHY_SOURCE_TYPES.map((st) => (
                      <option key={st} value={st}>
                        {st}
                      </option>
                    ))}
                  </Select>
                </div>
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">
                    Registered Source Record
                  </label>
                  <Select
                    aria-label="Registered source"
                    value={sourceId}
                    onChange={(e) => setSourceId(e.target.value)}
                  >
                    <option value="">None / External reference</option>
                    {sources.map((s) => (
                      <option key={s.id} value={s.id}>
                        {s.source_name}
                      </option>
                    ))}
                  </Select>
                </div>
                <div>
                  <label className="mb-1 block text-xs font-medium text-slate-700">
                    Confidence Level
                  </label>
                  <Select
                    aria-label="Confidence level"
                    value={confidenceLevel}
                    onChange={(e) => setConfidenceLevel(e.target.value)}
                  >
                    {BOUNDARY_CONFIDENCE_LEVELS.map((c) => (
                      <option key={c} value={c}>
                        {c}
                      </option>
                    ))}
                  </Select>
                </div>
                <Input
                  aria-label="Source document title"
                  placeholder="Source document reference (required)"
                  value={sourceDocument}
                  onChange={(e) => setSourceDocument(e.target.value)}
                />
                <Input
                  aria-label="Digitization method"
                  placeholder="Digitization method (e.g. qgis_manual)"
                  value={digitizationMethod}
                  onChange={(e) => setDigitizationMethod(e.target.value)}
                />
                <div className="grid grid-cols-2 gap-2">
                  <Input
                    aria-label="Source date"
                    type="date"
                    value={sourceDate}
                    onChange={(e) => setSourceDate(e.target.value)}
                  />
                  <Input
                    aria-label="Positional accuracy meters"
                    type="number"
                    min="0"
                    placeholder="Accuracy (m)"
                    value={positionalAccuracyM}
                    onChange={(e) => setPositionalAccuracyM(e.target.value)}
                  />
                </div>
              </div>
              <div className="grid gap-3 md:grid-cols-2">
                <Input
                  aria-label="Source URL"
                  placeholder="Source URL (optional https://...)"
                  value={sourceUrl}
                  onChange={(e) => setSourceUrl(e.target.value)}
                />
                <Input
                  aria-label="Submission notes"
                  placeholder="Provenance / caveats notes (optional)"
                  value={candidateNotes}
                  onChange={(e) => setCandidateNotes(e.target.value)}
                />
              </div>

              <div className="flex flex-wrap items-center justify-between gap-2 border-t border-slate-100 pt-3">
                <p className="text-[11px] text-amber-800">
                  All uploads enter as <strong>draft</strong> or <strong>needs_review</strong>{" "}
                  with <code>is_authoritative = false</code>. Official confirmation requires
                  Commissioner / Super Admin review below.
                </p>
                <div className="flex gap-2">
                  <Button
                    variant="outline"
                    disabled={!preflight?.ok || submitCandidateMutation.isPending}
                    onClick={() => submitCandidateMutation.mutate(false)}
                  >
                    Save as Draft
                  </Button>
                  <Button
                    disabled={!preflight?.ok || submitCandidateMutation.isPending}
                    onClick={() => submitCandidateMutation.mutate(true)}
                  >
                    Submit for Review
                  </Button>
                </div>
              </div>
            </>
          )}
        </CardContent>
      </Card>

      <Card>
        <CardHeader>
          <CardTitle>Boundary Version History & Governance Approval Workflow</CardTitle>
        </CardHeader>
        <CardContent className="space-y-3">
          {canEditGeography && (
            <div className="flex flex-col gap-2 rounded border border-slate-200 bg-slate-50 p-3">
              <label className="text-xs font-medium text-slate-700">
                Reviewer Notes (required when rejecting — min 5 chars; recommended for
                official approval/rollback)
              </label>
              <Input
                aria-label="Boundary governance review notes"
                placeholder="e.g. Verified against AP Gazette Ward Schedule page 12 or Rejected due to canal mismatch"
                value={reviewNotes}
                onChange={(e) => setReviewNotes(e.target.value)}
              />
              {!canApproveOfficial && (
                <p className="text-[11px] text-amber-800">
                  Only <code>commissioner</code> or <code>super_admin</code> can execute{" "}
                  <strong>Approve Officially</strong> or <strong>Rollback</strong>.
                </p>
              )}
            </div>
          )}

          {versions.length === 0 ? (
            <p className="text-xs text-slate-500">
              No candidate or historical geometry versions recorded for {ward.ward_code}.
            </p>
          ) : (
            <div className="space-y-2">
              {versions.map((v) => {
                const report = v.validation_report as
                  | { area_m2?: number; overlap_warnings?: unknown[] }
                  | null;
                const overlapsCount = Array.isArray(report?.overlap_warnings)
                  ? report.overlap_warnings.length
                  : 0;
                return (
                  <div
                    key={v.id}
                    className="flex flex-col justify-between gap-3 rounded border border-slate-200 p-3 md:flex-row md:items-center"
                  >
                    <div className="space-y-1 text-xs">
                      <div className="flex flex-wrap items-center gap-2">
                        <span className="font-semibold text-slate-900">
                          v{v.version_number}
                        </span>
                        <Badge className={verificationBadgeStyle(v.verification_status)}>
                          {v.verification_status}
                        </Badge>
                        {v.is_authoritative && (
                          <Badge className="border-emerald-300 bg-emerald-50 text-emerald-900">
                            Authoritative Active
                          </Badge>
                        )}
                        <span className="text-slate-500">
                          {formatDateTime(v.created_at)}
                        </span>
                      </div>
                      <p className="text-slate-700">
                        Source: {v.source_document ?? v.geography_source} · Method:{" "}
                        {v.digitization_method ?? "-"} · Confidence:{" "}
                        {v.confidence_level ?? "-"}
                      </p>
                      <p className="text-[11px] text-slate-500">
                        PostGIS QA Area:{" "}
                        {report?.area_m2 != null
                          ? `${(Number(report.area_m2) / 1e6).toFixed(3)} km²`
                          : "-"}{" "}
                        · Inter-ward Overlap Warnings: {overlapsCount}
                      </p>
                    </div>
                    {canEditGeography && (
                      <div className="flex flex-wrap gap-1.5">
                        {v.verification_status === "draft" && (
                          <Button
                            size="sm"
                            variant="outline"
                            disabled={reviewMutation.isPending}
                            onClick={() =>
                              reviewMutation.mutate({
                                versionId: v.id,
                                action: "submitted_for_review",
                              })
                            }
                          >
                            Submit for Review
                          </Button>
                        )}
                        {v.verification_status === "needs_review" && (
                          <Button
                            size="sm"
                            variant="outline"
                            disabled={reviewMutation.isPending}
                            onClick={() =>
                              reviewMutation.mutate({
                                versionId: v.id,
                                action: "verified_against_source",
                              })
                            }
                          >
                            Verify Against Source
                          </Button>
                        )}
                        {canApproveOfficial &&
                          v.verification_status !== "municipally_approved" &&
                          v.verification_status !== "rejected" &&
                          v.verification_status !== "superseded" && (
                            <Button
                              size="sm"
                              disabled={reviewMutation.isPending}
                              onClick={() =>
                                reviewMutation.mutate({
                                  versionId: v.id,
                                  action: "approved_official",
                                })
                              }
                            >
                              Approve Officially
                            </Button>
                          )}
                        {canApproveOfficial &&
                          v.verification_status === "superseded" && (
                            <Button
                              size="sm"
                              variant="outline"
                              disabled={reviewMutation.isPending}
                              onClick={() =>
                                reviewMutation.mutate({
                                  versionId: v.id,
                                  action: "rolled_back",
                                })
                              }
                            >
                              Rollback to Version
                            </Button>
                          )}
                        {v.verification_status !== "rejected" &&
                          v.verification_status !== "superseded" && (
                            <Button
                              size="sm"
                              variant="danger"
                              disabled={reviewMutation.isPending}
                              onClick={() =>
                                reviewMutation.mutate({
                                  versionId: v.id,
                                  action: "rejected",
                                })
                              }
                            >
                              Reject
                            </Button>
                          )}
                      </div>
                    )}
                  </div>
                );
              })}
            </div>
          )}

          {approvals.length > 0 && (
            <div className="border-t border-slate-100 pt-3">
              <h4 className="mb-2 text-xs font-semibold uppercase tracking-wide text-slate-600">
                Immutable Approval Audit Trail
              </h4>
              <div className="space-y-1.5 text-xs">
                {approvals.map((a) => (
                  <div
                    key={a.id}
                    className="flex flex-wrap items-center justify-between gap-2 rounded bg-slate-50 px-3 py-1.5"
                  >
                    <div>
                      <span className="font-semibold">{a.action}</span> ·{" "}
                      <code>{a.previous_status ?? "none"}</code> -&gt;{" "}
                      <code>{a.new_status}</code>{" "}
                      {a.reviewer_role ? `(${a.reviewer_role})` : ""}
                      {a.notes ? ` — "${a.notes}"` : ""}
                    </div>
                    <span className="text-[11px] text-slate-500">
                      {formatDateTime(a.created_at)}
                    </span>
                  </div>
                ))}
              </div>
            </div>
          )}
        </CardContent>
      </Card>
    </div>
  );
}
