import React, { useState } from "react";
import { AlertTriangle, CheckCircle2, ClipboardList, Clock, RefreshCw } from "lucide-react";
import { useOperationalKpis, useWardSummaries, useWasteReports } from "@/lib/queries";
import {
  formatDateTime,
  formatMinutes,
  formatPercentRate,
  PRIORITY_BADGE_CLASSES,
  STATUS_BADGE_CLASSES,
  STATUS_LABELS,
} from "@/lib/utils";
import {
  Alert,
  Badge,
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  DataState,
  Select,
} from "@/components/ui/primitives";

export function OverviewPage() {
  const [days, setDays] = useState(30);
  const kpisQuery = useOperationalKpis(undefined, days);
  const wardsQuery = useWardSummaries(days);
  const recentQuery = useWasteReports({ limit: 8 });

  const kpi = kpisQuery.data;
  const isStale =
    kpi?.dataFreshnessAt &&
    Date.now() - new Date(kpi.dataFreshnessAt).getTime() > 15 * 60 * 1000;

  return (
    <div className="space-y-5">
      <div className="flex flex-wrap items-center justify-between gap-4 rounded-md border border-slate-200 bg-white px-5 py-4 shadow-[0_1px_2px_rgba(15,45,82,0.04)]">
        <div>
          <p className="text-[11px] font-bold uppercase tracking-wider text-[#0f2d52]">
            Command &amp; Sanitation Directorate
          </p>
          <h1 className="mt-0.5 text-xl font-bold tracking-tight text-slate-900">
            Operational Overview
          </h1>
          <p className="mt-0.5 text-xs text-slate-600">
            Live municipal sanitation metrics computed directly from authoritative PostgreSQL records.
          </p>
        </div>

        <div className="flex items-center gap-2">
          <Select
            aria-label="Date window"
            value={String(days)}
            onChange={(e) => setDays(Number(e.target.value))}
            className="w-36"
          >
            <option value="7">Last 7 days</option>
            <option value="30">Last 30 days</option>
            <option value="90">Last 90 days</option>
          </Select>
          <Button
            variant="outline"
            size="md"
            onClick={() => {
              void kpisQuery.refetch();
              void wardsQuery.refetch();
              void recentQuery.refetch();
            }}
          >
            <RefreshCw className="h-4 w-4" />
            Refresh
          </Button>
        </div>
      </div>

      {kpi && (
        <div className="flex flex-wrap items-center justify-between gap-2 rounded-[5px] border border-slate-200 bg-white px-4 py-2 text-xs text-slate-600">
          <span>
            Reporting Window: <strong className="text-slate-800">{formatDateTime(kpi.windowStart)}</strong> to{" "}
            <strong className="text-slate-800">{formatDateTime(kpi.windowEnd)}</strong>
          </span>
          <span className="tabular-nums">
            Authoritative Refresh: <strong className="text-slate-800">{formatDateTime(kpi.dataFreshnessAt)}</strong>
          </span>
        </div>
      )}

      {isStale && (
        <Alert variant="warning" title="Stale dashboard snapshot">
          Metrics shown were computed more than 15 minutes ago. Click Refresh to query the backend.
        </Alert>
      )}

      <DataState
        isLoading={kpisQuery.isLoading}
        error={kpisQuery.error}
        onRetry={() => void kpisQuery.refetch()}
      >
        {kpi && (
          <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
            <MetricTile
              label="Total Reports"
              value={String(kpi.totalReports)}
              subtext="Non-deleted submissions in window"
              icon={ClipboardList}
            />
            <MetricTile
              label="Resolution Rate"
              value={formatPercentRate(kpi.resolutionRate)}
              subtext={`Resolved / Verified (${kpi.verifiedReports} verified)`}
              icon={CheckCircle2}
            />
            <MetricTile
              label="Median / P90 Resolution"
              value={`${formatMinutes(kpi.medianResolutionMinutes)} / ${formatMinutes(kpi.p90ResolutionMinutes)}`}
              subtext="From submitted_at to verified resolved_at"
              icon={Clock}
            />
            <MetricTile
              label="Overdue Active Reports"
              value={String(kpi.overdueReports)}
              subtext={`Rework ${formatPercentRate(kpi.reworkRate)} · Reopen ${formatPercentRate(kpi.reopenedRate)}`}
              icon={AlertTriangle}
              highlight={kpi.overdueReports > 0}
            />
          </div>
        )}
      </DataState>

      <div className="grid gap-6 lg:grid-cols-2">
        <Card>
          <CardHeader>
            <CardTitle>Ward Backlog Summary</CardTitle>
          </CardHeader>
          <CardContent>
            <DataState
              isLoading={wardsQuery.isLoading}
              error={wardsQuery.error}
              isEmpty={(wardsQuery.data?.length ?? 0) === 0}
              emptyTitle="No wards configured"
              emptyDescription="Import ward definitions or verify ward assignment scope."
              onRetry={() => void wardsQuery.refetch()}
            >
              <div className="overflow-x-auto">
                <table className="w-full text-left text-xs">
                  <thead className="border-b border-slate-200 bg-slate-50 text-slate-600">
                    <tr>
                      <th className="px-2 py-2.5 font-semibold">Ward</th>
                      <th className="px-2 py-2.5 font-semibold">Geography</th>
                      <th className="px-2 py-2.5 text-right font-semibold">Open</th>
                      <th className="px-2 py-2.5 text-right font-semibold">Overdue</th>
                      <th className="px-2 py-2.5 text-right font-semibold">Resolved</th>
                    </tr>
                  </thead>
                  <tbody className="divide-y divide-slate-100 tabular-nums">
                    {(wardsQuery.data ?? []).map((w) => (
                      <tr key={w.ward_id} className="hover:bg-slate-50/70">
                        <td className="px-2 py-2.5 font-medium text-slate-900">
                          {w.ward_code} — {w.ward_name_en}
                        </td>
                        <td className="px-2 py-2.5">
                          <Badge
                            className={
                              w.is_authoritative
                                ? "border-emerald-200 bg-emerald-50 text-emerald-800"
                                : "border-amber-200 bg-amber-50 text-amber-800"
                            }
                          >
                            {w.boundary_status}
                          </Badge>
                        </td>
                        <td className="px-2 py-2.5 text-right">{w.open_backlog}</td>
                        <td className="px-2 py-2.5 text-right font-semibold text-rose-700">
                          {w.overdue_reports}
                        </td>
                        <td className="px-2 py-2.5 text-right font-medium text-emerald-700">
                          {w.resolved_reports}
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            </DataState>
          </CardContent>
        </Card>

        <Card>
          <CardHeader>
            <CardTitle>Recent Incoming Reports</CardTitle>
          </CardHeader>
          <CardContent>
            <DataState
              isLoading={recentQuery.isLoading}
              error={recentQuery.error}
              isEmpty={(recentQuery.data?.length ?? 0) === 0}
              emptyTitle="No waste reports yet"
              emptyDescription="Citizen submissions within your authorized ward scope appear here."
              onRetry={() => void recentQuery.refetch()}
            >
              <ul className="divide-y divide-slate-100">
                {(recentQuery.data ?? []).map((r) => (
                  <li key={r.id} className="flex items-center justify-between gap-3 py-2.5 text-xs">
                    <div className="min-w-0">
                      <p className="font-mono font-semibold text-[#0f2d52]">{r.tracking_number}</p>
                      <p className="truncate text-slate-500">
                        {r.waste_categories?.name_en ?? "Category"} ·{" "}
                        {r.wards?.ward_code ?? "Unassigned Ward"}
                      </p>
                    </div>
                    <div className="flex shrink-0 items-center gap-1.5">
                      <Badge className={PRIORITY_BADGE_CLASSES[r.priority]}>{r.priority}</Badge>
                      <Badge className={STATUS_BADGE_CLASSES[r.status]}>
                        {STATUS_LABELS[r.status]}
                      </Badge>
                    </div>
                  </li>
                ))}
              </ul>
            </DataState>
          </CardContent>
        </Card>
      </div>
    </div>
  );
}

function MetricTile({
  label,
  value,
  subtext,
  icon: Icon,
  highlight = false,
}: {
  label: string;
  value: string;
  subtext: string;
  icon: React.ComponentType<{ className?: string }>;
  highlight?: boolean;
}) {
  return (
    <Card
      className={
        highlight
          ? "border-rose-200 border-t-2 border-t-rose-700 bg-rose-50/30"
          : "border-t-2 border-t-[#0f2d52]"
      }
    >
      <CardContent className="p-4">
        <div className="flex items-start justify-between gap-2">
          <p className="text-[11px] font-semibold uppercase tracking-wider text-slate-500">{label}</p>
          <Icon className={highlight ? "h-4 w-4 text-rose-700" : "h-4 w-4 text-[#0f2d52]"} />
        </div>
        <p className="mt-1.5 text-2xl font-bold tracking-tight text-slate-900 tabular-nums">
          {value}
        </p>
        <p className="mt-1 text-[11px] text-slate-500">{subtext}</p>
      </CardContent>
    </Card>
  );
}
