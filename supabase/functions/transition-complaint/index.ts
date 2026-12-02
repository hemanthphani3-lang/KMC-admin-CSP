import { z } from "https://esm.sh/zod@3.25.0";
import {
  errorResponse,
  getRequestId,
  handlePreflight,
  jsonResponse,
  logStructured,
} from "../_shared/http.ts";
import { requireAuthenticatedContext } from "../_shared/auth.ts";
import { parseJsonBody, uuidSchema } from "../_shared/validation.ts";

const transitionSchema = z.object({
  reportId: uuidSchema,
  toStatus: z.enum([
    "under_review",
    "verified",
    "rejected",
    "duplicate",
    "cleanup_submitted",
    "awaiting_verification",
    "rework_required",
    "resolved",
    "reopened",
  ]),
  expectedVersion: z.number().int().positive(),
  reasonCode: z.string().trim().min(2).max(64).optional(),
  reasonText: z.string().trim().min(10).max(1000).optional(),
  canonicalReportId: uuidSchema.optional(),
  priority: z.enum(["low", "medium", "high", "critical"]).optional(),
});

Deno.serve(async (req) => {
  const preflight = handlePreflight(req);
  if (preflight) return preflight;

  const requestId = getRequestId(req);
  const auth = await requireAuthenticatedContext(req, [
    "super_admin",
    "commissioner",
    "sanitation_officer",
    "ward_officer",
    "supervisor",
    "citizen",
  ]);
  if (!auth.ok) {
    return errorResponse(auth.code, auth.message, requestId);
  }

  const parsed = await parseJsonBody(req, transitionSchema);
  if (!parsed.ok) {
    return errorResponse("VALIDATION_ERROR", parsed.message, requestId, { issues: parsed.issues });
  }

  const { data, error } = await auth.ctx.userClient.rpc("transition_waste_report", {
    p_report_id: parsed.data.reportId,
    p_to_status: parsed.data.toStatus,
    p_expected_version: parsed.data.expectedVersion,
    p_reason_code: parsed.data.reasonCode ?? null,
    p_reason_text: parsed.data.reasonText ?? null,
    p_canonical_report_id: parsed.data.canonicalReportId ?? null,
    p_priority: parsed.data.priority ?? null,
  });

  if (error) {
    const msg = error.message ?? "State transition failed";
    if (msg.includes("VERSION_CONFLICT")) {
      return errorResponse("VERSION_CONFLICT", msg, requestId);
    }
    if (msg.includes("INVALID_TRANSITION")) {
      return errorResponse("INVALID_TRANSITION", msg, requestId);
    }
    if (msg.includes("Forbidden")) {
      return errorResponse("FORBIDDEN_ROLE", msg, requestId);
    }
    logStructured("warn", { request_id: requestId, fn: "transition-complaint", error: msg });
    return errorResponse("VALIDATION_ERROR", msg, requestId);
  }

  return jsonResponse({ transition: data?.[0] ?? null }, 200, requestId);
});
