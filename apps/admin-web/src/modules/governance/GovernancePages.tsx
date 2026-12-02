import React, { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { getSupabaseClient } from "@/lib/supabase";
import { useAdminAuth } from "@/modules/auth/AuthContext";
import { formatDateTime } from "@/lib/utils";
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

export function NotificationsPage() {
  const qc = useQueryClient();
  const auth = useAdminAuth();

  const inboxQuery = useQuery({
    queryKey: ["admin-notifications", auth.userId],
    queryFn: async () => {
      const { data, error } = await getSupabaseClient()
        .from("notifications")
        .select("id, notification_type, title_en, body_en, is_read, created_at")
        .order("created_at", { ascending: false })
        .limit(50);
      if (error) throw new Error(error.message);
      return data ?? [];
    },
  });

  const outboxQuery = useQuery({
    queryKey: ["notification-outbox-diag"],
    enabled: auth.isCitywide,
    queryFn: async () => {
      const { data, error } = await getSupabaseClient()
        .from("notification_outbox")
        .select("id, channel, template_key, status, retry_count, last_attempt_at, created_at")
        .order("created_at", { ascending: false })
        .limit(30);
      if (error) throw new Error(error.message);
      return data ?? [];
    },
  });

  const markReadMutation = useMutation({
    mutationFn: async (id: string) => {
      const { error } = await getSupabaseClient()
        .from("notifications")
        .update({ is_read: true, read_at: new Date().toISOString() })
        .eq("id", id);
      if (error) throw new Error(error.message);
    },
    onSuccess: () => void qc.invalidateQueries({ queryKey: ["admin-notifications"] }),
  });

  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-xl font-semibold text-slate-900">Notifications & Outbox Health</h1>
        <p className="text-xs text-slate-500">In-app operational alerts and transactional notification outbox queue status.</p>
      </div>

      <Card>
        <CardHeader>
          <CardTitle>Your Notifications</CardTitle>
        </CardHeader>
        <CardContent>
          <DataState isLoading={inboxQuery.isLoading} error={inboxQuery.error} isEmpty={(inboxQuery.data?.length ?? 0) === 0} emptyTitle="No notifications">
            <ul className="divide-y divide-slate-100 text-xs">
              {(inboxQuery.data ?? []).map((n) => (
                <li key={n.id} className="flex items-center justify-between gap-3 py-2.5">
                  <div>
                    <p className="font-semibold text-slate-900">{n.title_en}</p>
                    <p className="text-slate-600">{n.body_en}</p>
                  </div>
                  <div className="flex items-center gap-2">
                    <span className="text-[11px] text-slate-400">{formatDateTime(n.created_at)}</span>
                    {!n.is_read && (
                      <Button size="sm" variant="outline" onClick={() => markReadMutation.mutate(n.id)}>
                        Mark read
                      </Button>
                    )}
                  </div>
                </li>
              ))}
            </ul>
          </DataState>
        </CardContent>
      </Card>

      {auth.isCitywide && (
        <Card>
          <CardHeader>
            <CardTitle>Transactional Notification Outbox (Diagnostics)</CardTitle>
          </CardHeader>
          <CardContent>
            <DataState isLoading={outboxQuery.isLoading} error={outboxQuery.error} isEmpty={(outboxQuery.data?.length ?? 0) === 0}>
              <table className="w-full text-left text-xs tabular-nums">
                <thead className="border-b border-slate-200 text-slate-500">
                  <tr>
                    <th className="py-2 pr-3">Channel</th>
                    <th className="py-2 pr-3">Template</th>
                    <th className="py-2 pr-3">Status</th>
                    <th className="py-2 pr-3">Retries</th>
                    <th className="py-2">Created</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-slate-100">
                  {(outboxQuery.data ?? []).map((o) => (
                    <tr key={o.id}>
                      <td className="py-2 pr-3">{o.channel}</td>
                      <td className="py-2 pr-3 font-mono">{o.template_key}</td>
                      <td className="py-2 pr-3"><Badge>{o.status}</Badge></td>
                      <td className="py-2 pr-3">{o.retry_count}</td>
                      <td className="py-2">{formatDateTime(o.created_at)}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </DataState>
          </CardContent>
        </Card>
      )}
    </div>
  );
}

export function AuditLogsPage() {
  const auditQuery = useQuery({
    queryKey: ["audit-logs"],
    queryFn: async () => {
      const { data, error } = await getSupabaseClient()
        .from("audit_logs")
        .select("id, actor_id, actor_role, action, resource_type, resource_id, outcome, created_at")
        .order("created_at", { ascending: false })
        .limit(100);
      if (error) throw new Error(error.message);
      return data ?? [];
    },
  });

  const accessQuery = useQuery({
    queryKey: ["data-access-logs"],
    queryFn: async () => {
      const { data, error } = await getSupabaseClient()
        .from("data_access_logs")
        .select("id, actor_id, actor_role, access_kind, resource_scope, record_count, created_at")
        .order("created_at", { ascending: false })
        .limit(50);
      if (error) throw new Error(error.message);
      return data ?? [];
    },
  });

  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-xl font-semibold text-slate-900">Immutable Audit & Access Logs</h1>
        <p className="text-xs text-slate-500">
          Append-only security and operational audit records enforced by PostgreSQL triggers.
        </p>
      </div>

      <Card>
        <CardHeader>
          <CardTitle>Security & State Audit Trail</CardTitle>
        </CardHeader>
        <CardContent>
          <DataState isLoading={auditQuery.isLoading} error={auditQuery.error} isEmpty={(auditQuery.data?.length ?? 0) === 0}>
            <div className="overflow-x-auto">
              <table className="w-full text-left text-xs tabular-nums">
                <thead className="border-b border-slate-200 text-slate-500">
                  <tr>
                    <th className="py-2 pr-3">Timestamp</th>
                    <th className="py-2 pr-3">Action</th>
                    <th className="py-2 pr-3">Actor Role</th>
                    <th className="py-2 pr-3">Resource</th>
                    <th className="py-2">Outcome</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-slate-100">
                  {(auditQuery.data ?? []).map((a) => (
                    <tr key={a.id}>
                      <td className="py-2 pr-3">{formatDateTime(a.created_at)}</td>
                      <td className="py-2 pr-3 font-mono">{a.action}</td>
                      <td className="py-2 pr-3">{a.actor_role ?? "system"}</td>
                      <td className="py-2 pr-3 font-mono">{a.resource_type}:{a.resource_id}</td>
                      <td className="py-2"><Badge>{a.outcome}</Badge></td>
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
          <CardTitle>Data Export & Signed Media Access Logs</CardTitle>
        </CardHeader>
        <CardContent>
          <DataState isLoading={accessQuery.isLoading} error={accessQuery.error} isEmpty={(accessQuery.data?.length ?? 0) === 0}>
            <table className="w-full text-left text-xs tabular-nums">
              <thead className="border-b border-slate-200 text-slate-500">
                <tr>
                  <th className="py-2 pr-3">Timestamp</th>
                  <th className="py-2 pr-3">Kind</th>
                  <th className="py-2 pr-3">Scope</th>
                  <th className="py-2">Rows</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100">
                {(accessQuery.data ?? []).map((d) => (
                  <tr key={d.id}>
                    <td className="py-2 pr-3">{formatDateTime(d.created_at)}</td>
                    <td className="py-2 pr-3 font-mono">{d.access_kind}</td>
                    <td className="py-2 pr-3">{d.resource_scope}</td>
                    <td className="py-2">{d.record_count ?? "—"}</td>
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

export function ConfigurationPage() {
  const historyQuery = useQuery({
    queryKey: ["configuration-history"],
    queryFn: async () => {
      const { data, error } = await getSupabaseClient()
        .from("configuration_history")
        .select("id, config_key, previous_value, new_value, change_reason, changed_at")
        .order("changed_at", { ascending: false });
      if (error) throw new Error(error.message);
      return data ?? [];
    },
  });

  const jobsQuery = useQuery({
    queryKey: ["job-execution-logs"],
    queryFn: async () => {
      const { data, error } = await getSupabaseClient()
        .from("job_execution_logs")
        .select("id, job_name, run_key, status, records_processed, started_at, finished_at")
        .order("started_at", { ascending: false })
        .limit(30);
      if (error) throw new Error(error.message);
      return data ?? [];
    },
  });

  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-xl font-semibold text-slate-900">System Configuration & Scheduled Jobs</h1>
        <p className="text-xs text-slate-500">Configuration change audit trail and idempotent background job execution logs.</p>
      </div>

      <Card>
        <CardHeader>
          <CardTitle>Configuration Change History</CardTitle>
        </CardHeader>
        <CardContent>
          <DataState isLoading={historyQuery.isLoading} error={historyQuery.error} isEmpty={(historyQuery.data?.length ?? 0) === 0} emptyTitle="No configuration changes logged yet">
            <table className="w-full text-left text-xs tabular-nums">
              <thead className="border-b border-slate-200 text-slate-500">
                <tr>
                  <th className="py-2 pr-3">Key</th>
                  <th className="py-2 pr-3">New Value</th>
                  <th className="py-2 pr-3">Reason</th>
                  <th className="py-2">Changed</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100">
                {(historyQuery.data ?? []).map((c) => (
                  <tr key={c.id}>
                    <td className="py-2 pr-3 font-mono">{c.config_key}</td>
                    <td className="py-2 pr-3 font-mono">{JSON.stringify(c.new_value)}</td>
                    <td className="py-2 pr-3">{c.change_reason}</td>
                    <td className="py-2">{formatDateTime(c.changed_at)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </DataState>
        </CardContent>
      </Card>

      <Card>
        <CardHeader>
          <CardTitle>Scheduled Job Execution Log</CardTitle>
        </CardHeader>
        <CardContent>
          <DataState isLoading={jobsQuery.isLoading} error={jobsQuery.error} isEmpty={(jobsQuery.data?.length ?? 0) === 0} emptyTitle="No scheduled runs recorded">
            <table className="w-full text-left text-xs tabular-nums">
              <thead className="border-b border-slate-200 text-slate-500">
                <tr>
                  <th className="py-2 pr-3">Job</th>
                  <th className="py-2 pr-3">Run Key</th>
                  <th className="py-2 pr-3">Status</th>
                  <th className="py-2 pr-3">Processed</th>
                  <th className="py-2">Started</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100">
                {(jobsQuery.data ?? []).map((j) => (
                  <tr key={j.id}>
                    <td className="py-2 pr-3 font-mono">{j.job_name}</td>
                    <td className="py-2 pr-3 font-mono">{j.run_key}</td>
                    <td className="py-2 pr-3"><Badge>{j.status}</Badge></td>
                    <td className="py-2 pr-3">{j.records_processed}</td>
                    <td className="py-2">{formatDateTime(j.started_at)}</td>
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

export function SecurityControlsPage() {
  const incidentsQuery = useQuery({
    queryKey: ["system-incidents"],
    queryFn: async () => {
      const { data, error } = await getSupabaseClient()
        .from("system_incidents")
        .select("id, incident_code, severity, component, title, status, opened_at")
        .order("opened_at", { ascending: false });
      if (error) throw new Error(error.message);
      return data ?? [];
    },
  });

  const dsrQuery = useQuery({
    queryKey: ["data-subject-requests"],
    queryFn: async () => {
      const { data, error } = await getSupabaseClient()
        .from("data_subject_requests")
        .select("id, user_id, request_type, status, reason, requested_at")
        .order("requested_at", { ascending: false });
      if (error) throw new Error(error.message);
      return data ?? [];
    },
  });

  const [mfaUri, setMfaUri] = useState<string | null>(null);
  const [mfaMsg, setMfaMsg] = useState<string | null>(null);

  const enrollTotp = async () => {
    setMfaMsg(null);
    const { data, error } = await getSupabaseClient().auth.mfa.enroll({ factorType: "totp" });
    if (error || !data) {
      setMfaMsg(error?.message ?? "MFA enrollment failed.");
      return;
    }
    setMfaUri(data.totp.uri);
    setMfaMsg("Scan QR/URI in your authenticator app and confirm in Supabase Auth.");
  };

  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-xl font-semibold text-slate-900">Administrative Security Controls</h1>
        <p className="text-xs text-slate-500">MFA enrollment, incident response ledger, and citizen data subject requests.</p>
      </div>

      <Card>
        <CardHeader>
          <CardTitle>Operator Multi-Factor Authentication (TOTP)</CardTitle>
        </CardHeader>
        <CardContent className="space-y-3 text-xs">
          {mfaMsg && <Alert variant="info">{mfaMsg}</Alert>}
          {mfaUri && <Input readOnly value={mfaUri} aria-label="TOTP enrollment URI" />}
          <Button size="sm" onClick={() => void enrollTotp()}>
            Enroll Authenticator TOTP Factor
          </Button>
        </CardContent>
      </Card>

      <Card>
        <CardHeader>
          <CardTitle>System Incidents</CardTitle>
        </CardHeader>
        <CardContent>
          <DataState isLoading={incidentsQuery.isLoading} error={incidentsQuery.error} isEmpty={(incidentsQuery.data?.length ?? 0) === 0} emptyTitle="No active system incidents">
            <table className="w-full text-left text-xs tabular-nums">
              <thead className="border-b border-slate-200 text-slate-500">
                <tr>
                  <th className="py-2 pr-3">Code</th>
                  <th className="py-2 pr-3">Severity</th>
                  <th className="py-2 pr-3">Component</th>
                  <th className="py-2 pr-3">Title</th>
                  <th className="py-2">Status</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100">
                {(incidentsQuery.data ?? []).map((inc) => (
                  <tr key={inc.id}>
                    <td className="py-2 pr-3 font-mono">{inc.incident_code}</td>
                    <td className="py-2 pr-3 uppercase">{inc.severity}</td>
                    <td className="py-2 pr-3">{inc.component}</td>
                    <td className="py-2 pr-3">{inc.title}</td>
                    <td className="py-2"><Badge>{inc.status}</Badge></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </DataState>
        </CardContent>
      </Card>

      <Card>
        <CardHeader>
          <CardTitle>Data Subject Privacy Requests</CardTitle>
        </CardHeader>
        <CardContent>
          <DataState isLoading={dsrQuery.isLoading} error={dsrQuery.error} isEmpty={(dsrQuery.data?.length ?? 0) === 0} emptyTitle="No data subject requests">
            <table className="w-full text-left text-xs tabular-nums">
              <thead className="border-b border-slate-200 text-slate-500">
                <tr>
                  <th className="py-2 pr-3">User ID</th>
                  <th className="py-2 pr-3">Type</th>
                  <th className="py-2 pr-3">Reason</th>
                  <th className="py-2 pr-3">Status</th>
                  <th className="py-2">Requested</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100">
                {(dsrQuery.data ?? []).map((dsr) => (
                  <tr key={dsr.id}>
                    <td className="py-2 pr-3 font-mono">{dsr.user_id}</td>
                    <td className="py-2 pr-3">{dsr.request_type}</td>
                    <td className="py-2 pr-3">{dsr.reason}</td>
                    <td className="py-2 pr-3"><Badge>{dsr.status}</Badge></td>
                    <td className="py-2">{formatDateTime(dsr.requested_at)}</td>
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
