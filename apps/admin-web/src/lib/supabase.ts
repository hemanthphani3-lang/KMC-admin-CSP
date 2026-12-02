import { createClient, type SupabaseClient } from "@supabase/supabase-js";
import type { ApiErrorCode, ApiErrorEnvelope } from "@kmc/api-contracts";
import { getAdminEnv } from "./env";

export class EdgeApiError extends Error {
  readonly code: ApiErrorCode | "NETWORK_ERROR";
  readonly status: number;
  readonly requestId: string;
  readonly details?: Record<string, unknown>;

  constructor(params: {
    code: ApiErrorCode | "NETWORK_ERROR";
    message: string;
    status: number;
    requestId: string;
    details?: Record<string, unknown>;
  }) {
    super(params.message);
    this.name = "EdgeApiError";
    this.code = params.code;
    this.status = params.status;
    this.requestId = params.requestId;
    this.details = params.details;
  }
}

let cachedClient: SupabaseClient | null = null;

export function getSupabaseClient(): SupabaseClient {
  if (cachedClient) return cachedClient;
  const env = getAdminEnv();
  const url = env.supabaseUrl || "http://localhost:54321";
  const key = env.supabasePublishableKey || "unconfigured-placeholder-key";
  cachedClient = createClient(url, key, {
    auth: {
      persistSession: true,
      autoRefreshToken: true,
      detectSessionInUrl: true,
    },
  });
  return cachedClient;
}

export async function invokeEdgeFunction<TResponse>(
  functionName: string,
  body: unknown
): Promise<TResponse> {
  const env = getAdminEnv();
  if (!env.isConfigured) {
    throw new EdgeApiError({
      code: "INTERNAL_ERROR",
      message: "Supabase environment variables are not configured.",
      status: 500,
      requestId: crypto.randomUUID(),
    });
  }

  const supabase = getSupabaseClient();
  const {
    data: { session },
  } = await supabase.auth.getSession();

  const requestId = crypto.randomUUID();
  let resp: Response;
  try {
    resp = await fetch(`${env.supabaseUrl}/functions/v1/${functionName}`, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        apikey: env.supabasePublishableKey,
        "x-request-id": requestId,
        ...(session?.access_token ? { Authorization: `Bearer ${session.access_token}` } : {}),
      },
      body: JSON.stringify(body),
    });
  } catch (fetchErr) {
    // Undeployed Supabase Edge Functions reject CORS preflight without ACAO headers,
    // causing browser fetch() to throw TypeError ("Failed to fetch").
    return invokeEdgeFallback<TResponse>(supabase, functionName, body, requestId, fetchErr);
  }

  if (resp.status === 404) {
    return invokeEdgeFallback<TResponse>(supabase, functionName, body, requestId);
  }

  const text = await resp.text();
  let json: unknown = null;
  try {
    json = text ? JSON.parse(text) : null;
  } catch {
    json = null;
  }

  if (!resp.ok) {
    const errBody = json as ApiErrorEnvelope | null;
    throw new EdgeApiError({
      code: errBody?.error?.code ?? "INTERNAL_ERROR",
      message: errBody?.error?.message ?? `Request failed with HTTP ${resp.status}`,
      status: resp.status,
      requestId: errBody?.error?.request_id ?? requestId,
      details: errBody?.error?.details,
    });
  }

  return json as TResponse;
}

async function invokeEdgeFallback<TResponse>(
  supabase: SupabaseClient,
  functionName: string,
  body: unknown,
  requestId: string,
  fetchErr?: unknown
): Promise<TResponse> {
  const payload = (body ?? {}) as Record<string, unknown>;

  if (functionName === "transition-complaint") {
    const { data, error } = await supabase.rpc("transition_waste_report", {
      p_report_id: payload.reportId,
      p_to_status: payload.toStatus,
      p_expected_version: payload.expectedVersion,
      p_reason_code: payload.reasonCode ?? null,
      p_reason_text: payload.reasonText ?? null,
      p_canonical_report_id: payload.canonicalReportId ?? null,
      p_priority: payload.priority ?? null,
    });
    if (error) {
      throw new EdgeApiError({
        code: "VALIDATION_ERROR",
        message: error.message,
        status: 400,
        requestId,
      });
    }
    const rows = Array.isArray(data) ? data : [];
    return { transition: rows[0] ?? null } as TResponse;
  }

  if (functionName === "assign-complaint") {
    const items = Array.isArray(payload.items)
      ? (payload.items as Array<Record<string, unknown>>)
      : [];
    const results: Array<{
      reportId: string;
      ok: boolean;
      assignmentId?: string;
      newReportVersion?: number;
      errorCode?: string;
      message?: string;
    }> = [];

    for (const item of items) {
      const { data, error } = await supabase.rpc("assign_waste_report", {
        p_report_id: item.reportId,
        p_expected_report_version: item.expectedReportVersion,
        p_team_id: item.teamId ?? null,
        p_assigned_worker_id: item.assignedWorkerId ?? null,
        p_supervisor_id: item.supervisorId ?? null,
        p_priority: item.priority ?? null,
        p_instructions: item.instructions ?? null,
        p_due_at: item.dueAt ?? null,
      });
      if (error || !Array.isArray(data) || data.length === 0) {
        results.push({
          reportId: String(item.reportId ?? ""),
          ok: false,
          errorCode: "VALIDATION_ERROR",
          message: error?.message ?? "Assignment failed",
        });
      } else {
        results.push({
          reportId: String(item.reportId ?? ""),
          ok: true,
          assignmentId: (data[0] as Record<string, unknown>).assignment_id as string | undefined,
          newReportVersion: (data[0] as Record<string, unknown>).new_report_version as
            | number
            | undefined,
        });
      }
    }
    const succeeded = results.filter((r) => r.ok).length;
    return {
      total: results.length,
      succeeded,
      failed: results.length - succeeded,
      results,
    } as TResponse;
  }

  if (functionName === "get-signed-media-url") {
    const bucket = String(payload.bucket ?? "");
    const storagePath = String(payload.storagePath ?? "");
    const { data, error } = await supabase.storage
      .from(bucket)
      .createSignedUrl(storagePath, 120);
    if (!error && data?.signedUrl) {
      return { signed_url: data.signedUrl } as TResponse;
    }

    const { data: blobData, error: dlError } = await supabase.storage
      .from(bucket)
      .download(storagePath);
    if (!dlError && blobData && typeof URL.createObjectURL === "function") {
      return { signed_url: URL.createObjectURL(blobData) } as TResponse;
    }

    throw new EdgeApiError({
      code: "STORAGE_UNAVAILABLE",
      message: dlError?.message ?? error?.message ?? "Unable to generate signed media URL.",
      status: 500,
      requestId,
    });
  }

  if (functionName === "export-operational-report") {
    return exportOperationalReportFallback(
      supabase,
      typeof payload.wardId === "string" ? payload.wardId : undefined
    ) as Promise<TResponse>;
  }

  const fetchDetail =
    fetchErr instanceof Error && fetchErr.message ? ` (${fetchErr.message})` : "";
  throw new EdgeApiError({
    code: fetchErr ? "NETWORK_ERROR" : "INTERNAL_ERROR",
    message: fetchErr
      ? `Edge Function '${functionName}' is not deployed or could not be reached via CORS/network${fetchDetail}. Deploy Supabase Edge Functions or check project connectivity.`
      : `Edge Function '${functionName}' is not deployed on this Supabase project yet.`,
    status: fetchErr ? 503 : 404,
    requestId,
  });
}

export async function exportOperationalReportFallback(
  supabase: SupabaseClient,
  wardId?: string
): Promise<{ count: number; records: Array<Record<string, unknown>> }> {
  let q = supabase
    .from("waste_reports")
    .select(
      "id, tracking_number, status, priority, ward_id, locality_id, landmark_text, submitted_at, verified_at, assigned_at, resolved_at, sla_due_at"
    )
    .is("soft_deleted_at", null)
    .order("submitted_at", { ascending: false })
    .limit(500);
  if (wardId) {
    q = q.eq("ward_id", wardId);
  }
  const { data, error } = await q;
  if (error) {
    throw new EdgeApiError({
      code: "INTERNAL_ERROR",
      message: error.message,
      status: 500,
      requestId: crypto.randomUUID(),
    });
  }
  const records = (data ?? []) as Array<Record<string, unknown>>;
  return { count: records.length, records };
}

export function recordsToCsv(records: Array<Record<string, unknown>>): string {
  const headers = [
    "id",
    "tracking_number",
    "status",
    "priority",
    "ward_id",
    "locality_id",
    "landmark_text",
    "submitted_at",
    "verified_at",
    "assigned_at",
    "resolved_at",
    "sla_due_at",
  ];
  const escape = (val: unknown) => {
    const str = val === null || val === undefined ? "" : String(val);
    return /[",\n\r]/.test(str) ? `"${str.replace(/"/g, '""')}"` : str;
  };
  return [headers.join(","), ...records.map((r) => headers.map((h) => escape(r[h])).join(","))].join("\n");
}

