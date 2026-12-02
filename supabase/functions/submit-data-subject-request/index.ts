import { z } from "https://esm.sh/zod@3.25.0";
import {
  errorResponse,
  getRequestId,
  handlePreflight,
  jsonResponse,
} from "../_shared/http.ts";
import { requireAuthenticatedContext } from "../_shared/auth.ts";
import { parseJsonBody } from "../_shared/validation.ts";

const dsrSchema = z.object({
  requestType: z.enum(["account_deletion", "data_export", "rectification"]),
  reason: z.string().trim().min(5).max(1000),
});

Deno.serve(async (req) => {
  const preflight = handlePreflight(req);
  if (preflight) return preflight;

  const requestId = getRequestId(req);
  const auth = await requireAuthenticatedContext(req);
  if (!auth.ok) {
    return errorResponse(auth.code, auth.message, requestId);
  }

  const parsed = await parseJsonBody(req, dsrSchema);
  if (!parsed.ok) {
    return errorResponse("VALIDATION_ERROR", parsed.message, requestId, { issues: parsed.issues });
  }

  const { data: dsr, error } = await auth.ctx.userClient
    .from("data_subject_requests")
    .insert({
      user_id: auth.ctx.userId,
      request_type: parsed.data.requestType,
      status: "submitted",
      reason: parsed.data.reason,
    })
    .select("id, request_type, status, requested_at")
    .single();

  if (error || !dsr) {
    return errorResponse("INTERNAL_ERROR", error?.message ?? "Failed to file data subject request.", requestId);
  }

  if (parsed.data.requestType === "account_deletion") {
    await auth.ctx.adminClient
      .from("profiles")
      .update({ account_status: "deletion_requested" })
      .eq("id", auth.ctx.userId)
      .eq("account_status", "active");
  }

  await auth.ctx.adminClient.from("audit_logs").insert({
    request_id: requestId,
    actor_id: auth.ctx.userId,
    actor_role: auth.ctx.roles[0]?.role ?? "citizen",
    action: "submit_data_subject_request",
    resource_type: "data_subject_requests",
    resource_id: dsr.id,
    outcome: "success",
    after_state: { request_type: dsr.request_type },
  });

  return jsonResponse(dsr, 201, requestId);
});
