import { z } from "https://esm.sh/zod@3.25.0";
import {
  CORS_HEADERS,
  errorResponse,
  getRequestId,
  handlePreflight,
  jsonResponse,
} from "../_shared/http.ts";
import { requireAuthenticatedContext } from "../_shared/auth.ts";
import { parseJsonBody, uuidSchema } from "../_shared/validation.ts";

const exportSchema = z.object({
  format: z.enum(["csv", "json"]).default("csv"),
  wardId: uuidSchema.optional(),
  fromDate: z.string().datetime().optional(),
  toDate: z.string().datetime().optional(),
  purposeReason: z.string().trim().min(5).max(300),
});

function escapeCsv(val: unknown): string {
  const s = String(val ?? "");
  const needsQuote = /[",\n\r]/.test(s);
  // Neutralize spreadsheet formula injection
  const safe = /^[=+\-@]/.test(s) ? `'${s}` : s;
  return needsQuote ? `"${safe.replace(/"/g, '""')}"` : safe;
}

Deno.serve(async (req) => {
  const preflight = handlePreflight(req);
  if (preflight) return preflight;

  const requestId = getRequestId(req);
  const auth = await requireAuthenticatedContext(req, [
    "super_admin",
    "commissioner",
    "sanitation_officer",
    "ward_officer",
  ]);
  if (!auth.ok) {
    return errorResponse(auth.code, auth.message, requestId);
  }

  const parsed = await parseJsonBody(req, exportSchema);
  if (!parsed.ok) {
    return errorResponse("VALIDATION_ERROR", parsed.message, requestId, { issues: parsed.issues });
  }

  let query = auth.ctx.userClient
    .from("waste_reports")
    .select("tracking_number, status, priority, ward_id, geography_confirmed, out_of_jurisdiction, reopen_count, rework_count, submitted_at, verified_at, assigned_at, resolved_at")
    .is("soft_deleted_at", null)
    .order("submitted_at", { ascending: false })
    .limit(5000);

  if (parsed.data.wardId) {
    query = query.eq("ward_id", parsed.data.wardId);
  }
  if (parsed.data.fromDate) {
    query = query.gte("submitted_at", parsed.data.fromDate);
  }
  if (parsed.data.toDate) {
    query = query.lte("submitted_at", parsed.data.toDate);
  }

  const { data: rows, error } = await query;
  if (error) {
    return errorResponse("INTERNAL_ERROR", error.message, requestId);
  }

  const records = rows ?? [];
  await auth.ctx.adminClient.from("data_access_logs").insert({
    request_id: requestId,
    actor_id: auth.ctx.userId,
    actor_role: auth.ctx.roles[0]?.role,
    access_kind: parsed.data.format === "csv" ? "export_csv" : "export_json",
    resource_scope: parsed.data.wardId ? `ward:${parsed.data.wardId}` : "authorized_wards",
    record_count: records.length,
    filter_criteria: parsed.data,
    purpose_reason: parsed.data.purposeReason,
  });

  if (parsed.data.format === "json") {
    return jsonResponse({ exported_at: new Date().toISOString(), count: records.length, records }, 200, requestId);
  }

  const headers = [
    "tracking_number",
    "status",
    "priority",
    "ward_id",
    "geography_confirmed",
    "out_of_jurisdiction",
    "reopen_count",
    "rework_count",
    "submitted_at",
    "verified_at",
    "assigned_at",
    "resolved_at",
  ];
  const lines = [
    headers.join(","),
    ...records.map((r) => headers.map((h) => escapeCsv((r as Record<string, unknown>)[h])).join(",")),
  ];

  return new Response(lines.join("\n"), {
    status: 200,
    headers: {
      ...CORS_HEADERS,
      "Content-Type": "text/csv; charset=utf-8",
      "Content-Disposition": `attachment; filename="kmc-reports-export-${Date.now()}.csv"`,
      "X-Request-Id": requestId,
    },
  });
});
