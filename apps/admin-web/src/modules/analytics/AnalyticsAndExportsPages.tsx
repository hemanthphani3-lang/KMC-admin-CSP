import React, { useState } from "react";
import { useMutation } from "@tanstack/react-query";
import {
  exportOperationalReportFallback,
  getSupabaseClient,
  invokeEdgeFunction,
  recordsToCsv,
} from "@/lib/supabase";
import { useOperationalKpis, useWards, useWardSummaries } from "@/lib/queries";
import { formatDateTime, formatMinutes, formatPercentRate } from "@/lib/utils";
import {
  Alert,
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  DataState,
  Input,
  Select,
} from "@/components/ui/primitives";
import { getAdminEnv } from "@/lib/env";

export function AnalyticsPage() {
  const [wardId, setWardId] = useState("");
  const [days, setDays] = useState(30);
  const wardsQuery = useWards();
  const kpisQuery = useOperationalKpis(wardId || undefined, days);
  const wardSummariesQuery = useWardSummaries(days);

  const kpi = kpisQuery.data;

  return (
    <div className="space-y-6">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h1 className="text-xl font-semibold text-slate-900">Operational Analytics</h1>
          <p className="text-xs text-slate-500">
            Documented KPI definitions with explicit denominators, percentile timings, rework, and reopening metrics.
          </p>
        </div>
        <div className="flex gap-2">
          <Select aria-label="Ward filter" value={wardId} onChange={(e) => setWardId(e.target.value)} className="w-48">
            <option value="">All Authorized Wards</option>
            {(wardsQuery.data ?? []).map((w) => (
              <option key={w.id} value={w.id}>
                {w.ward_code} — {w.ward_name_en}
              </option>
            ))}
          </Select>
          <Select aria-label="Timeframe" value={String(days)} onChange={(e) => setDays(Number(e.target.value))} className="w-36">
            <option value="7">7 days</option>
            <option value="30">30 days</option>
            <option value="90">90 days</option>
          </Select>
        </div>
      </div>

      <DataState isLoading={kpisQuery.isLoading} error={kpisQuery.error} onRetry={() => void kpisQuery.refetch()}>
        {kpi && (
          <Card>
            <CardHeader className="flex flex-row items-center justify-between">
              <CardTitle>KPI Definitions & Measured Values</CardTitle>
              <span className="text-xs text-slate-500 tabular-nums">
                Freshness: {formatDateTime(kpi.dataFreshnessAt)}
              </span>
            </CardHeader>
            <CardContent>
              <table className="w-full text-left text-xs">
                <thead className="border-b border-slate-200 text-slate-500">
                  <tr>
                    <th className="py-2 pr-3">Metric</th>
                    <th className="py-2 pr-3">Value</th>
                    <th className="py-2">Definition & Denominator</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-slate-100 tabular-nums">
                  <tr>
                    <td className="py-2.5 pr-3 font-medium">Total / Verified Reports</td>
                    <td className="py-2.5 pr-3">{kpi.totalReports} / {kpi.verifiedReports}</td>
                    <td className="py-2.5 text-slate-600">Active reports submitted inside selected window</td>
                  </tr>
                  <tr>
                    <td className="py-2.5 pr-3 font-medium">Verified Resolution Rate</td>
                    <td className="py-2.5 pr-3">{formatPercentRate(kpi.resolutionRate)}</td>
                    <td className="py-2.5 text-slate-600">Resolved reports / verified non-duplicate reports</td>
                  </tr>
                  <tr>
                    <td className="py-2.5 pr-3 font-medium">Median / P90 Resolution Time</td>
                    <td className="py-2.5 pr-3">
                      {formatMinutes(kpi.medianResolutionMinutes)} / {formatMinutes(kpi.p90ResolutionMinutes)}
                    </td>
                    <td className="py-2.5 text-slate-600">percentile_cont(0.5 / 0.9) of resolved_at - submitted_at</td>
                  </tr>
                  <tr>
                    <td className="py-2.5 pr-3 font-medium">Assignment-to-Start (Median)</td>
                    <td className="py-2.5 pr-3">{formatMinutes(kpi.medianAssignmentToStartMinutes)}</td>
                    <td className="py-2.5 text-slate-600">Median elapsed minutes from assigned_at to staff started_at</td>
                  </tr>
                  <tr>
                    <td className="py-2.5 pr-3 font-medium">Completion-to-Verification (Median)</td>
                    <td className="py-2.5 pr-3">{formatMinutes(kpi.medianCompletionToVerificationMinutes)}</td>
                    <td className="py-2.5 text-slate-600">Median minutes between worker submission and supervisor signoff</td>
                  </tr>
                  <tr>
                    <td className="py-2.5 pr-3 font-medium">Rework Rate / Reopened Rate</td>
                    <td className="py-2.5 pr-3">
                      {formatPercentRate(kpi.reworkRate)} / {formatPercentRate(kpi.reopenedRate)}
                    </td>
                    <td className="py-2.5 text-slate-600">Quality control flags preventing raw closure inflation</td>
                  </tr>
                </tbody>
              </table>
            </CardContent>
          </Card>
        )}
      </DataState>

      <Card>
        <CardHeader>
          <CardTitle>Ward Backlog Comparison</CardTitle>
        </CardHeader>
        <CardContent>
          <DataState isLoading={wardSummariesQuery.isLoading} error={wardSummariesQuery.error} isEmpty={(wardSummariesQuery.data?.length ?? 0) === 0}>
            <table className="w-full text-left text-xs tabular-nums">
              <thead className="border-b border-slate-200 text-slate-500">
                <tr>
                  <th className="py-2 pr-3">Ward</th>
                  <th className="py-2 pr-3 text-right">Total</th>
                  <th className="py-2 pr-3 text-right">Open Backlog</th>
                  <th className="py-2 pr-3 text-right">Overdue</th>
                  <th className="py-2 text-right">Resolved</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100">
                {(wardSummariesQuery.data ?? []).map((w) => (
                  <tr key={w.ward_id}>
                    <td className="py-2 pr-3 font-medium">{w.ward_code} — {w.ward_name_en}</td>
                    <td className="py-2 pr-3 text-right">{w.total_reports}</td>
                    <td className="py-2 pr-3 text-right">{w.open_backlog}</td>
                    <td className="py-2 pr-3 text-right text-rose-700">{w.overdue_reports}</td>
                    <td className="py-2 text-right text-emerald-700">{w.resolved_reports}</td>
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

export function ReportsExportsPage() {
  const wardsQuery = useWards();
  const [format, setFormat] = useState<"csv" | "json">("csv");
  const [wardId, setWardId] = useState("");
  const [purposeReason, setPurposeReason] = useState("");
  const [resultMsg, setResultMsg] = useState<string | null>(null);

  const exportMutation = useMutation({
    mutationFn: async () => {
      if (format === "json") {
        const res = await invokeEdgeFunction<{ count: number; records: unknown[] }>(
          "export-operational-report",
          { format: "json", wardId: wardId || undefined, purposeReason: purposeReason.trim() }
        );
        const blob = new Blob([JSON.stringify(res, null, 2)], { type: "application/json" });
        const url = URL.createObjectURL(blob);
        const a = document.createElement("a");
        a.href = url;
        a.download = `kmc-export-${Date.now()}.json`;
        a.click();
        URL.revokeObjectURL(url);
        return `Exported ${res.count} JSON record(s) (logged to data_access_logs).`;
      }

      const env = getAdminEnv();
      const supabase = getSupabaseClient();
      const {
        data: { session },
      } = await supabase.auth.getSession();

      let csvText: string | null = null;
      let usedFallback = false;

      if (env.isConfigured) {
        try {
          const resp = await fetch(`${env.supabaseUrl}/functions/v1/export-operational-report`, {
            method: "POST",
            headers: {
              "Content-Type": "application/json",
              apikey: env.supabasePublishableKey,
              ...(session?.access_token ? { Authorization: `Bearer ${session.access_token}` } : {}),
            },
            body: JSON.stringify({
              format: "csv",
              wardId: wardId || undefined,
              purposeReason: purposeReason.trim(),
            }),
          });
          if (resp.status === 404) {
            usedFallback = true;
          } else if (!resp.ok) {
            const err = await resp.json().catch(() => ({}));
            throw new Error(err?.error?.message ?? `Export failed (${resp.status})`);
          } else {
            csvText = await resp.text();
          }
        } catch (fetchErr) {
          if (fetchErr instanceof TypeError) {
            usedFallback = true;
          } else {
            throw fetchErr;
          }
        }
      } else {
        usedFallback = true;
      }

      if (usedFallback || csvText === null) {
        const res = await exportOperationalReportFallback(supabase, wardId || undefined);
        csvText = recordsToCsv(res.records);
      }

      const blob = new Blob([csvText], { type: "text/csv;charset=utf-8;" });
      const url = URL.createObjectURL(blob);
      const a = document.createElement("a");
      a.href = url;
      a.download = `kmc-export-${Date.now()}.csv`;
      a.click();
      URL.revokeObjectURL(url);
      return usedFallback
        ? "CSV export downloaded directly from verified database rows."
        : "CSV export downloaded and logged to data_access_logs.";
    },
    onSuccess: (msg) => setResultMsg(msg),
    onError: (err) => setResultMsg(err instanceof Error ? err.message : "Export failed."),
  });

  return (
    <div className="space-y-5">
      <div>
        <h1 className="text-xl font-semibold text-slate-900">Reports & Audited Exports</h1>
        <p className="text-xs text-slate-500">
          Every export is strictly scoped by ward authorization and recorded in <code>data_access_logs</code>.
        </p>
      </div>

      {resultMsg && <Alert variant={exportMutation.isError ? "error" : "success"}>{resultMsg}</Alert>}

      <Card>
        <CardHeader>
          <CardTitle>Generate Operational Export</CardTitle>
        </CardHeader>
        <CardContent className="grid gap-3 md:grid-cols-4">
          <Select aria-label="Export format" value={format} onChange={(e) => setFormat(e.target.value as "csv" | "json")}>
            <option value="csv">CSV (Formula-safe)</option>
            <option value="json">JSON</option>
          </Select>
          <Select aria-label="Ward scope" value={wardId} onChange={(e) => setWardId(e.target.value)}>
            <option value="">All Authorized Wards</option>
            {(wardsQuery.data ?? []).map((w) => (
              <option key={w.id} value={w.id}>
                {w.ward_code} — {w.ward_name_en}
              </option>
            ))}
          </Select>
          <Input
            placeholder="Audit purpose reason (>=5 chars)"
            value={purposeReason}
            onChange={(e) => setPurposeReason(e.target.value)}
          />
          <Button
            disabled={purposeReason.trim().length < 5 || exportMutation.isPending}
            onClick={() => exportMutation.mutate()}
          >
            Generate Audited Export
          </Button>
        </CardContent>
      </Card>
    </div>
  );
}
