import { z } from "https://esm.sh/zod@3.25.0";
import {
  errorResponse,
  getRequestId,
  handlePreflight,
  jsonResponse,
} from "../_shared/http.ts";
import { requireAuthenticatedContext } from "../_shared/auth.ts";
import { parseJsonBody, uuidSchema } from "../_shared/validation.ts";

const reopenSchema = z.object({
  reportId: uuidSchema,
  expectedVersion: z.number().int().positive(),
  reasonText: z.string().trim().min(10).max(1000),
});

Deno.serve(async (req) => {
  const preflight = handlePreflight(req);
  if (preflight) return preflight;

  const requestId = getRequestId(req);
  const auth = await requireAuthenticatedContext(req, [
    "citizen",
    "ward_officer",
    "sanitation_officer",
    "commissioner",
    "super_admin",
  ]);
  if (!auth.ok) {
    return errorResponse(auth.code, auth.message, requestId);
  }

  const parsed = await parseJsonBody(req, reopenSchema);
  if (!parsed.ok) {
    return errorResponse("VALIDATION_ERROR", parsed.message, requestId, { issues: parsed.issues });
  }

  const { data, error } = await auth.ctx.userClient.rpc("transition_waste_report", {
    p_report_id: parsed.data.reportId,
    p_to_status: "reopened",
    p_expected_version: parsed.data.expectedVersion,
    p_reason_code: "CITIZEN_OR_OFFICER_REOPEN",
    p_reason_text: parsed.data.reasonText,
  });

  if (error || !data || data.length === 0) {
    const msg = error?.message ?? "Reopen failed";
    if (msg.includes("VERSION_CONFLICT")) return errorResponse("VERSION_CONFLICT", msg, requestId);
    if (msg.includes("Forbidden")) return errorResponse("FORBIDDEN_ROLE", msg, requestId);
    return errorResponse("VALIDATION_ERROR", msg, requestId);
  }

  return jsonResponse({ transition: data[0] }, 200, requestId);
});
