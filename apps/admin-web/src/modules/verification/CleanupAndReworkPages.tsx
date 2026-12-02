import React, { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { getSupabaseClient, invokeEdgeFunction } from "@/lib/supabase";
import { useWasteReports } from "@/lib/queries";
import { formatDateTime, STATUS_BADGE_CLASSES, STATUS_LABELS } from "@/lib/utils";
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
} from "@/components/ui/primitives";

export function CleanupVerificationPage() {
  const qc = useQueryClient();
  const awaitingQuery = useWasteReports({ status: "awaiting_verification" });
  const [reasonMap, setReasonMap] = useState<Record<string, string>>({});
  const [msg, setMsg] = useState<{ type: "success" | "error"; text: string } | null>(null);

  const evidenceQuery = useQuery({
    queryKey: ["awaiting-evidence", (awaitingQuery.data ?? []).map((r) => r.id).join(",")],
    enabled: (awaitingQuery.data?.length ?? 0) > 0,
    queryFn: async () => {
      const reportIds = (awaitingQuery.data ?? []).map((r) => r.id);
      const { data, error } = await getSupabaseClient()
        .from("task_evidence")
        .select("id, report_id, evidence_phase, storage_bucket, storage_path, is_location_anomalous, distance_from_report_m, device_captured_at, server_received_at")
        .in("report_id", reportIds);
      if (error) throw new Error(error.message);
      return data ?? [];
    },
  });

  const decideMutation = useMutation({
    mutationFn: (payload: {
      reportId: string;
      toStatus: "resolved" | "rework_required";
      expectedVersion: number;
      reasonText?: string;
    }) =>
      invokeEdgeFunction("transition-complaint", {
        reportId: payload.reportId,
        toStatus: payload.toStatus,
        expectedVersion: payload.expectedVersion,
        reasonCode: payload.toStatus === "resolved" ? "VERIFIED_CLEAN" : "REWORK_DIRECTED",
        reasonText: payload.reasonText,
      }),
    onSuccess: (_d, vars) => {
      setMsg({
        type: "success",
        text: `Cleanup decision saved: ${STATUS_LABELS[vars.toStatus]}.`,
      });
      void qc.invalidateQueries({ queryKey: ["waste-reports"] });
    },
    onError: (err) =>
      setMsg({
        type: "error",
        text: err instanceof Error ? err.message : "Verification action failed.",
      }),
  });

  return (
    <div className="space-y-5">
      <div>
        <h1 className="text-xl font-semibold text-slate-900">Cleanup Verification</h1>
        <p className="text-xs text-slate-500">
          Inspect staff before/after evidence, distance checks, and approve resolution or issue rework directives.
        </p>
      </div>

      {msg && <Alert variant={msg.type === "error" ? "error" : "success"}>{msg.text}</Alert>}

      <DataState
        isLoading={awaitingQuery.isLoading}
        error={awaitingQuery.error}
        isEmpty={(awaitingQuery.data?.length ?? 0) === 0}
        emptyTitle="No cleanups awaiting verification"
      >
        <div className="grid gap-4">
          {(awaitingQuery.data ?? []).map((r) => {
            const evList = (evidenceQuery.data ?? []).filter((e) => e.report_id === r.id);
            const reason = reasonMap[r.id] ?? "";
            return (
              <Card key={r.id}>
                <CardHeader className="flex flex-row items-center justify-between py-3">
                  <div className="flex items-center gap-2">
                    <span className="font-mono text-sm font-semibold">{r.tracking_number}</span>
                    <Badge className={STATUS_BADGE_CLASSES[r.status]}>
                      {STATUS_LABELS[r.status]}
                    </Badge>
                  </div>
                  <span className="text-xs text-slate-500">v{r.version}</span>
                </CardHeader>
                <CardContent className="space-y-4">
                  <div className="grid gap-3 md:grid-cols-2">
                    {evList.map((ev) => (
                      <div key={ev.id} className="rounded border border-slate-200 p-3 text-xs">
                        <div className="flex items-center justify-between">
                          <Badge>{ev.evidence_phase.toUpperCase()}</Badge>
                          {ev.is_location_anomalous && (
                            <Badge className="border-rose-200 bg-rose-50 text-rose-800">
                              Distance Anomaly ({ev.distance_from_report_m}m)
                            </Badge>
                          )}
                        </div>
                        <p className="mt-1 text-[11px] text-slate-500">
                          Server received: {formatDateTime(ev.server_received_at)}
                        </p>
                        <PrivateMediaImage
                          bucket={ev.storage_bucket}
                          storagePath={ev.storage_path}
                          alt={`${ev.evidence_phase} evidence`}
                          buttonLabel="View Signed Photo"
                          className="mt-2 max-h-44 rounded border object-contain"
                        />
                      </div>
                    ))}
                  </div>

                  <div className="flex flex-wrap items-center gap-2 border-t border-slate-100 pt-3">
                    <Input
                      placeholder="Supervisor notes / rework reason (>=10 chars for rework)"
                      className="max-w-md"
                      value={reason}
                      onChange={(e) => setReasonMap((p) => ({ ...p, [r.id]: e.target.value }))}
                    />
                    <Button
                      size="sm"
                      disabled={decideMutation.isPending}
                      onClick={() =>
                        decideMutation.mutate({
                          reportId: r.id,
                          toStatus: "resolved",
                          expectedVersion: r.version,
                          reasonText: reason.trim() || "Verified cleanup satisfactory",
                        })
                      }
                    >
                      Approve & Resolve
                    </Button>
                    <Button
                      size="sm"
                      variant="danger"
                      disabled={decideMutation.isPending || reason.trim().length < 10}
                      onClick={() =>
                        decideMutation.mutate({
                          reportId: r.id,
                          toStatus: "rework_required",
                          expectedVersion: r.version,
                          reasonText: reason.trim(),
                        })
                      }
                    >
                      Request Rework
                    </Button>
                  </div>
                </CardContent>
              </Card>
            );
          })}
        </div>
      </DataState>
    </div>
  );
}

export function ReworkManagementPage() {
  const reworkQuery = useWasteReports({ status: "rework_required" });

  return (
    <div className="space-y-5">
      <div>
        <h1 className="text-xl font-semibold text-slate-900">Rework Management</h1>
        <p className="text-xs text-slate-500">
          Active complaints returned to field staff for corrective cleanup.
        </p>
      </div>
      <Card>
        <CardContent>
          <DataState
            isLoading={reworkQuery.isLoading}
            error={reworkQuery.error}
            isEmpty={(reworkQuery.data?.length ?? 0) === 0}
            emptyTitle="No reports currently in rework"
          >
            <table className="w-full text-left text-xs">
              <thead className="border-b border-slate-200 text-slate-500">
                <tr>
                  <th className="py-2 pr-3">Tracking #</th>
                  <th className="py-2 pr-3">Ward</th>
                  <th className="py-2 pr-3">Rework Count</th>
                  <th className="py-2">SLA Due</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100 tabular-nums">
                {(reworkQuery.data ?? []).map((r) => (
                  <tr key={r.id}>
                    <td className="py-2 pr-3 font-mono font-semibold">{r.tracking_number}</td>
                    <td className="py-2 pr-3">{r.wards?.ward_code ?? "Unassigned"}</td>
                    <td className="py-2 pr-3">{r.rework_count}</td>
                    <td className="py-2">{formatDateTime(r.sla_due_at)}</td>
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

export function SlaEscalationsPage() {
  const targetsQuery = useQuery({
    queryKey: ["service-targets"],
    queryFn: async () => {
      const { data, error } = await getSupabaseClient()
        .from("service_targets")
        .select("id, priority, triage_sla_minutes, assignment_sla_minutes, resolution_sla_minutes, verification_sla_minutes, reopen_window_days, escalation_after_minutes, is_active")
        .order("priority");
      if (error) throw new Error(error.message);
      return data ?? [];
    },
  });

  const eventsQuery = useQuery({
    queryKey: ["report-sla-events"],
    queryFn: async () => {
      const { data, error } = await getSupabaseClient()
        .from("report_sla_events")
        .select("id, report_id, sla_stage, event_kind, due_at, triggered_at, escalated_to_role")
        .order("triggered_at", { ascending: false })
        .limit(100);
      if (error) throw new Error(error.message);
      return data ?? [];
    },
  });

  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-xl font-semibold text-slate-900">SLA & Escalation Management</h1>
        <p className="text-xs text-slate-500">
          Configured service targets and automated SLA breach / escalation records.
        </p>
      </div>

      <Card>
        <CardHeader>
          <CardTitle>Service Level Targets</CardTitle>
        </CardHeader>
        <CardContent>
          <DataState isLoading={targetsQuery.isLoading} error={targetsQuery.error} isEmpty={(targetsQuery.data?.length ?? 0) === 0}>
            <table className="w-full text-left text-xs tabular-nums">
              <thead className="border-b border-slate-200 text-slate-500">
                <tr>
                  <th className="py-2 pr-3">Priority</th>
                  <th className="py-2 pr-3">Triage (min)</th>
                  <th className="py-2 pr-3">Assign (min)</th>
                  <th className="py-2 pr-3">Resolve (min)</th>
                  <th className="py-2 pr-3">Verify (min)</th>
                  <th className="py-2">Reopen Window</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100">
                {(targetsQuery.data ?? []).map((t) => (
                  <tr key={t.id}>
                    <td className="py-2 pr-3 font-semibold uppercase">{t.priority}</td>
                    <td className="py-2 pr-3">{t.triage_sla_minutes}</td>
                    <td className="py-2 pr-3">{t.assignment_sla_minutes}</td>
                    <td className="py-2 pr-3">{t.resolution_sla_minutes}</td>
                    <td className="py-2 pr-3">{t.verification_sla_minutes}</td>
                    <td className="py-2">{t.reopen_window_days} days</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </DataState>
        </CardContent>
      </Card>

      <Card>
        <CardHeader>
          <CardTitle>Recent SLA Breach & Escalation Events</CardTitle>
        </CardHeader>
        <CardContent>
          <DataState
            isLoading={eventsQuery.isLoading}
            error={eventsQuery.error}
            isEmpty={(eventsQuery.data?.length ?? 0) === 0}
            emptyTitle="No SLA breaches recorded"
          >
            <table className="w-full text-left text-xs tabular-nums">
              <thead className="border-b border-slate-200 text-slate-500">
                <tr>
                  <th className="py-2 pr-3">Report ID</th>
                  <th className="py-2 pr-3">Stage</th>
                  <th className="py-2 pr-3">Event</th>
                  <th className="py-2 pr-3">Due</th>
                  <th className="py-2">Escalated To</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100">
                {(eventsQuery.data ?? []).map((ev) => (
                  <tr key={ev.id}>
                    <td className="py-2 pr-3 font-mono">{ev.report_id}</td>
                    <td className="py-2 pr-3">{ev.sla_stage}</td>
                    <td className="py-2 pr-3">
                      <Badge className="border-rose-200 bg-rose-50 text-rose-800">
                        {ev.event_kind}
                      </Badge>
                    </td>
                    <td className="py-2 pr-3">{formatDateTime(ev.due_at)}</td>
                    <td className="py-2">{ev.escalated_to_role ?? "—"}</td>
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
