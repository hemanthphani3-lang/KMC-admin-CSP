import React, { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { REPORT_PRIORITIES, REPORT_STATUSES, type ReportPriority, type ReportStatus } from "@kmc/shared-types";
import { getSupabaseClient, invokeEdgeFunction } from "@/lib/supabase";
import { useWasteReports, type WasteReportRow } from "@/lib/queries";
import {
  formatDateTime,
  PRIORITY_BADGE_CLASSES,
  STATUS_BADGE_CLASSES,
  STATUS_LABELS,
} from "@/lib/utils";
import { PrivateMediaImage } from "@/components/ui/PrivateMediaImage";
import {
  Alert,
  Badge,
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  DataState,
  Input,
  Select,
  Textarea,
} from "@/components/ui/primitives";

function ReportHistoryDrawer({
  report,
  onClose,
}: {
  report: WasteReportRow;
  onClose: () => void;
}) {
  const statusHistQuery = useQuery({
    queryKey: ["report-status-history", report.id],
    queryFn: async () => {
      const { data, error } = await getSupabaseClient()
        .from("report_status_history")
        .select("id, from_status, to_status, actor_role, reason_code, reason_text, report_version, created_at")
        .eq("report_id", report.id)
        .order("created_at", { ascending: true });
      if (error) throw new Error(error.message);
      return data ?? [];
    },
  });

  const mediaQuery = useQuery({
    queryKey: ["report-media", report.id],
    queryFn: async () => {
      const { data, error } = await getSupabaseClient()
        .from("report_media")
        .select("id, storage_bucket, storage_path, mime_type, byte_size, is_suspicious_reuse")
        .eq("report_id", report.id);
      if (error) throw new Error(error.message);
      return data ?? [];
    },
  });

  return (
    <Card className="border-civic-600/30">
      <CardHeader className="flex flex-row items-center justify-between">
        <div>
          <CardTitle className="font-mono">{report.tracking_number} — Inspection Record</CardTitle>
          <p className="text-xs text-slate-500">
            Version {report.version} · Source: {report.location_source} (±{report.location_accuracy_m ?? "—"}m)
          </p>
        </div>
        <Button variant="outline" size="sm" onClick={onClose}>
          Close
        </Button>
      </CardHeader>
      <CardContent className="grid gap-5 md:grid-cols-2">
        <div className="space-y-3 text-xs">
          <p className="font-semibold text-slate-800">Description & Location Metadata</p>
          <p className="rounded bg-slate-50 p-3 text-slate-700">
            {report.description || "No text description provided."}
          </p>
          <p className="text-slate-600">Landmark: {report.landmark_text ?? "None"}</p>
          <p className="text-slate-600">
            Geography Confirmed: {report.geography_confirmed ? "Yes (Official)" : "Unconfirmed"} · Out of Jurisdiction:{" "}
            {report.out_of_jurisdiction ? "Yes" : "No"}
          </p>

          <p className="pt-2 font-semibold text-slate-800">Private Media Evidence</p>
          {mediaQuery.error ? (
            <Alert variant="error" title="Failed to load media list">
              {mediaQuery.error instanceof Error ? mediaQuery.error.message : "Query error"}
            </Alert>
          ) : (mediaQuery.data ?? []).length === 0 ? (
            <p className="text-slate-500">No attached photos.</p>
          ) : (
            <div className="space-y-2">
              {(mediaQuery.data ?? []).map((m) => (
                <div key={m.id} className="rounded border border-slate-200 p-2">
                  <div className="flex items-center justify-between gap-2">
                    <span className="truncate font-mono text-[11px]">{m.storage_path}</span>
                    {m.is_suspicious_reuse && (
                      <Badge className="border-rose-200 bg-rose-50 text-rose-800">
                        Reused Image Hash
                      </Badge>
                    )}
                  </div>
                  <PrivateMediaImage
                    bucket={m.storage_bucket}
                    storagePath={m.storage_path}
                    alt={`Complaint evidence for ${report.tracking_number}`}
                    buttonLabel="Load Signed Image (Audited)"
                  />
                </div>
              ))}
            </div>
          )}
        </div>

        <div className="space-y-2 text-xs">
          <p className="font-semibold text-slate-800">Immutable Status Timeline</p>
          <DataState isLoading={statusHistQuery.isLoading} error={statusHistQuery.error}>
            <ul className="space-y-2">
              {(statusHistQuery.data ?? []).map((h) => (
                <li key={h.id} className="rounded border border-slate-100 bg-slate-50 p-2.5">
                  <div className="flex items-center justify-between">
                    <span className="font-medium">
                      {h.from_status ?? "NEW"} → {h.to_status}
                    </span>
                    <span className="tabular-nums text-[11px] text-slate-500">
                      v{h.report_version} · {formatDateTime(h.created_at)}
                    </span>
                  </div>
                  <p className="mt-1 text-slate-600">
                    Actor role: {h.actor_role}
                    {h.reason_text ? ` · ${h.reason_text}` : ""}
                  </p>
                </li>
              ))}
            </ul>
          </DataState>
        </div>
      </CardContent>
    </Card>
  );
}

export function ComplaintsPage() {
  const [status, setStatus] = useState<ReportStatus | "">("");
  const [priority, setPriority] = useState<ReportPriority | "">("");
  const [selected, setSelected] = useState<WasteReportRow | null>(null);
  const query = useWasteReports({ status, priority, limit: 150 });

  return (
    <div className="space-y-5">
      <div>
        <h1 className="text-xl font-semibold text-slate-900">Complaint Management</h1>
        <p className="text-xs text-slate-500">
          Ward-scoped complaint registry, location metadata, signed media access, and immutable status audit.
        </p>
      </div>

      <div className="flex flex-wrap gap-3">
        <Select
          aria-label="Filter complaint status"
          value={status}
          onChange={(e) => setStatus(e.target.value as ReportStatus | "")}
          className="w-48"
        >
          <option value="">All Statuses</option>
          {REPORT_STATUSES.map((s) => (
            <option key={s} value={s}>
              {STATUS_LABELS[s]}
            </option>
          ))}
        </Select>
        <Select
          aria-label="Filter complaint priority"
          value={priority}
          onChange={(e) => setPriority(e.target.value as ReportPriority | "")}
          className="w-44"
        >
          <option value="">All Priorities</option>
          {REPORT_PRIORITIES.map((p) => (
            <option key={p} value={p}>
              {p.toUpperCase()}
            </option>
          ))}
        </Select>
      </div>

      {selected && <ReportHistoryDrawer report={selected} onClose={() => setSelected(null)} />}

      <Card>
        <CardContent className="p-0">
          <DataState
            isLoading={query.isLoading}
            error={query.error}
            isEmpty={(query.data?.length ?? 0) === 0}
            emptyTitle="No complaints found"
            onRetry={() => void query.refetch()}
          >
            <div className="overflow-x-auto">
              <table className="w-full text-left text-xs">
                <thead className="border-b border-slate-200 bg-slate-50 text-slate-600">
                  <tr>
                    <th className="px-4 py-3 font-medium">Tracking #</th>
                    <th className="px-4 py-3 font-medium">Category</th>
                    <th className="px-4 py-3 font-medium">Ward</th>
                    <th className="px-4 py-3 font-medium">Priority</th>
                    <th className="px-4 py-3 font-medium">Status</th>
                    <th className="px-4 py-3 font-medium">Submitted</th>
                    <th className="px-4 py-3 font-medium">Inspect</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-slate-100 tabular-nums">
                  {(query.data ?? []).map((r) => (
                    <tr key={r.id} className="hover:bg-slate-50/70">
                      <td className="px-4 py-3 font-mono font-semibold">{r.tracking_number}</td>
                      <td className="px-4 py-3">{r.waste_categories?.name_en ?? "—"}</td>
                      <td className="px-4 py-3">
                        {r.wards?.ward_code ?? "Unassigned"}
                        {!r.geography_confirmed && (
                          <span className="ml-1 text-[10px] text-amber-700">(unconfirmed)</span>
                        )}
                      </td>
                      <td className="px-4 py-3">
                        <Badge className={PRIORITY_BADGE_CLASSES[r.priority]}>{r.priority}</Badge>
                      </td>
                      <td className="px-4 py-3">
                        <Badge className={STATUS_BADGE_CLASSES[r.status]}>
                          {STATUS_LABELS[r.status]}
                        </Badge>
                      </td>
                      <td className="px-4 py-3">{formatDateTime(r.submitted_at)}</td>
                      <td className="px-4 py-3">
                        <Button variant="outline" size="sm" onClick={() => setSelected(r)}>
                          Details
                        </Button>
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </DataState>
        </CardContent>
      </Card>
    </div>
  );
}

export function ComplaintVerificationPage() {
  const qc = useQueryClient();
  const submittedQuery = useWasteReports({ status: "submitted" });
  const reviewQuery = useWasteReports({ status: "under_review" });
  const reopenedQuery = useWasteReports({ status: "reopened" });

  const [reasonByReport, setReasonByReport] = useState<Record<string, string>>({});
  const [feedback, setFeedback] = useState<{ type: "success" | "error"; text: string } | null>(null);

  const transitionMutation = useMutation({
    mutationFn: (payload: {
      reportId: string;
      toStatus: ReportStatus;
      expectedVersion: number;
      reasonCode?: string;
      reasonText?: string;
    }) => invokeEdgeFunction("transition-complaint", payload),
    onSuccess: (_res, vars) => {
      setFeedback({ type: "success", text: `Report moved to ${STATUS_LABELS[vars.toStatus]}.` });
      void qc.invalidateQueries({ queryKey: ["waste-reports"] });
    },
    onError: (err) => {
      setFeedback({
        type: "error",
        text: err instanceof Error ? err.message : "State transition failed.",
      });
    },
  });

  const items = [
    ...(reopenedQuery.data ?? []),
    ...(submittedQuery.data ?? []),
    ...(reviewQuery.data ?? []),
  ];

  return (
    <div className="space-y-5">
      <div>
        <h1 className="text-xl font-semibold text-slate-900">Complaint Verification Triage</h1>
        <p className="text-xs text-slate-500">
          Review incoming and reopened reports via server-enforced state transitions.
        </p>
      </div>

      {feedback && (
        <Alert variant={feedback.type === "error" ? "error" : "success"}>{feedback.text}</Alert>
      )}

      <DataState
        isLoading={submittedQuery.isLoading || reviewQuery.isLoading || reopenedQuery.isLoading}
        error={submittedQuery.error ?? reviewQuery.error ?? reopenedQuery.error}
        isEmpty={items.length === 0}
        emptyTitle="Triage queue clear"
        emptyDescription="No complaints are currently awaiting initial verification."
      >
        <div className="grid gap-4">
          {items.map((r) => (
            <Card key={r.id}>
              <CardContent className="flex flex-col gap-4 p-4 lg:flex-row lg:items-center lg:justify-between">
                <div className="space-y-1">
                  <div className="flex items-center gap-2">
                    <span className="font-mono text-sm font-semibold">{r.tracking_number}</span>
                    <Badge className={STATUS_BADGE_CLASSES[r.status]}>
                      {STATUS_LABELS[r.status]}
                    </Badge>
                    <Badge className={PRIORITY_BADGE_CLASSES[r.priority]}>{r.priority}</Badge>
                  </div>
                  <p className="text-xs text-slate-700">{r.description || "No description"}</p>
                  <p className="text-[11px] text-slate-500">
                    Ward: {r.wards?.ward_code ?? "Unassigned"} · v{r.version} · Reopens:{" "}
                    {r.reopen_count}
                  </p>
                </div>

                <div className="flex flex-col gap-2 sm:flex-row sm:items-center">
                  {(r.status === "submitted" || r.status === "reopened") && (
                    <Button
                      size="sm"
                      disabled={transitionMutation.isPending}
                      onClick={() =>
                        transitionMutation.mutate({
                          reportId: r.id,
                          toStatus: "under_review",
                          expectedVersion: r.version,
                          reasonCode: "OFFICER_REVIEW_STARTED",
                        })
                      }
                    >
                      Claim into Under Review
                    </Button>
                  )}

                  {r.status === "under_review" && (
                    <>
                      <Input
                        aria-label={`Reason for ${r.tracking_number}`}
                        placeholder="Rejection reason (>=10 chars if rejecting)"
                        className="w-64"
                        value={reasonByReport[r.id] ?? ""}
                        onChange={(e) =>
                          setReasonByReport((prev) => ({ ...prev, [r.id]: e.target.value }))
                        }
                      />
                      <Button
                        size="sm"
                        disabled={transitionMutation.isPending}
                        onClick={() =>
                          transitionMutation.mutate({
                            reportId: r.id,
                            toStatus: "verified",
                            expectedVersion: r.version,
                            reasonCode: "OFFICER_VERIFIED",
                          })
                        }
                      >
                        Verify
                      </Button>
                      <Button
                        size="sm"
                        variant="danger"
                        disabled={
                          transitionMutation.isPending ||
                          (reasonByReport[r.id]?.trim().length ?? 0) < 10
                        }
                        onClick={() =>
                          transitionMutation.mutate({
                            reportId: r.id,
                            toStatus: "rejected",
                            expectedVersion: r.version,
                            reasonCode: "OFFICER_REJECTED",
                            reasonText: reasonByReport[r.id]?.trim(),
                          })
                        }
                      >
                        Reject
                      </Button>
                    </>
                  )}
                </div>
              </CardContent>
            </Card>
          ))}
        </div>
      </DataState>
    </div>
  );
}

export function DuplicateReviewPage() {
  const qc = useQueryClient();
  const [feedback, setFeedback] = useState<string | null>(null);

  const duplicatesQuery = useQuery({
    queryKey: ["report-duplicates"],
    queryFn: async () => {
      const { data, error } = await getSupabaseClient()
        .from("report_duplicates")
        .select(
          "id, duplicate_report_id, canonical_report_id, match_source, distance_meters, similarity_score, status, review_notes, created_at"
        )
        .order("created_at", { ascending: false });
      if (error) throw new Error(error.message);
      return data ?? [];
    },
  });

  const verifiedReportsQuery = useWasteReports({ status: "verified", limit: 100 });
  const [manualDupId, setManualDupId] = useState("");
  const [manualCanonId, setManualCanonId] = useState("");
  const [manualReason, setManualReason] = useState("");

  const linkDuplicateMutation = useMutation({
    mutationFn: async (input: {
      duplicateReportId: string;
      canonicalReportId: string;
      expectedVersion: number;
      reasonText: string;
    }) =>
      invokeEdgeFunction("transition-complaint", {
        reportId: input.duplicateReportId,
        toStatus: "duplicate",
        expectedVersion: input.expectedVersion,
        reasonCode: "CONFIRMED_DUPLICATE",
        reasonText: input.reasonText,
        canonicalReportId: input.canonicalReportId,
      }),
    onSuccess: () => {
      setFeedback("Report linked as duplicate (original record preserved).");
      setManualReason("");
      void qc.invalidateQueries({ queryKey: ["report-duplicates"] });
      void qc.invalidateQueries({ queryKey: ["waste-reports"] });
    },
    onError: (err) => setFeedback(err instanceof Error ? err.message : "Failed to link duplicate."),
  });

  const verifiedList = verifiedReportsQuery.data ?? [];
  const selectedDupReport = verifiedList.find((r) => r.id === manualDupId);

  return (
    <div className="space-y-5">
      <div>
        <h1 className="text-xl font-semibold text-slate-900">Duplicate Review</h1>
        <p className="text-xs text-slate-500">
          Inspect spatial proximity candidates and confirm canonical links (duplicates are never auto-deleted).
        </p>
      </div>

      {feedback && <Alert variant="info">{feedback}</Alert>}

      <Card>
        <CardHeader>
          <CardTitle>Link Verified Report as Duplicate of Canonical Report</CardTitle>
        </CardHeader>
        <CardContent className="grid gap-3 md:grid-cols-4">
          <Select
            aria-label="Duplicate report"
            value={manualDupId}
            onChange={(e) => setManualDupId(e.target.value)}
          >
            <option value="">Select duplicate (verified)...</option>
            {verifiedList.map((r) => (
              <option key={r.id} value={r.id}>
                {r.tracking_number}
              </option>
            ))}
          </Select>

          <Select
            aria-label="Canonical original report"
            value={manualCanonId}
            onChange={(e) => setManualCanonId(e.target.value)}
          >
            <option value="">Select canonical original...</option>
            {verifiedList
              .filter((r) => r.id !== manualDupId)
              .map((r) => (
                <option key={r.id} value={r.id}>
                  {r.tracking_number}
                </option>
              ))}
          </Select>

          <Input
            placeholder="Reason (>=10 chars)"
            value={manualReason}
            onChange={(e) => setManualReason(e.target.value)}
          />

          <Button
            disabled={
              !selectedDupReport ||
              !manualCanonId ||
              manualReason.trim().length < 10 ||
              linkDuplicateMutation.isPending
            }
            onClick={() => {
              if (!selectedDupReport) return;
              linkDuplicateMutation.mutate({
                duplicateReportId: selectedDupReport.id,
                canonicalReportId: manualCanonId,
                expectedVersion: selectedDupReport.version,
                reasonText: manualReason.trim(),
              });
            }}
          >
            Confirm Duplicate Link
          </Button>
        </CardContent>
      </Card>

      <Card>
        <CardHeader>
          <CardTitle>Duplicate Candidate & Confirmed Ledger</CardTitle>
        </CardHeader>
        <CardContent>
          <DataState
            isLoading={duplicatesQuery.isLoading}
            error={duplicatesQuery.error}
            isEmpty={(duplicatesQuery.data?.length ?? 0) === 0}
            emptyTitle="No duplicate pairs recorded"
          >
            <table className="w-full text-left text-xs">
              <thead className="border-b border-slate-200 text-slate-500">
                <tr>
                  <th className="py-2 pr-3">Duplicate ID</th>
                  <th className="py-2 pr-3">Canonical ID</th>
                  <th className="py-2 pr-3">Source</th>
                  <th className="py-2 pr-3">Distance</th>
                  <th className="py-2">Status</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100 tabular-nums">
                {(duplicatesQuery.data ?? []).map((d) => (
                  <tr key={d.id}>
                    <td className="py-2 pr-3 font-mono">{d.duplicate_report_id}</td>
                    <td className="py-2 pr-3 font-mono">{d.canonical_report_id}</td>
                    <td className="py-2 pr-3">{d.match_source}</td>
                    <td className="py-2 pr-3">
                      {d.distance_meters !== null ? `${d.distance_meters} m` : "—"}
                    </td>
                    <td className="py-2">
                      <Badge>{d.status}</Badge>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </DataState>
        </CardContent>
      </Card>
    </div>
  );
}
