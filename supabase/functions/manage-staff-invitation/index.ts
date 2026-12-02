import { z } from "https://esm.sh/zod@3.25.0";
import {
  errorResponse,
  getRequestId,
  handlePreflight,
  jsonResponse,
} from "../_shared/http.ts";
import { requireAuthenticatedContext } from "../_shared/auth.ts";
import { parseJsonBody, sha256Hex, uuidSchema } from "../_shared/validation.ts";

const manageInviteSchema = z.object({
  invitationId: uuidSchema,
  action: z.enum(["resend", "cancel"]),
  expiresInHours: z.number().int().min(1).max(168).default(72),
});

Deno.serve(async (req) => {
  const preflight = handlePreflight(req);
  if (preflight) return preflight;

  const requestId = getRequestId(req);
  const auth = await requireAuthenticatedContext(req, [
    "super_admin",
    "commissioner",
    "sanitation_officer",
  ]);
  if (!auth.ok) {
    return errorResponse(auth.code, auth.message, requestId);
  }

  const parsed = await parseJsonBody(req, manageInviteSchema);
  if (!parsed.ok) {
    return errorResponse("VALIDATION_ERROR", parsed.message, requestId, { issues: parsed.issues });
  }

  const { data: invite, error: fetchErr } = await auth.ctx.adminClient
    .from("staff_invitations")
    .select("*")
    .eq("id", parsed.data.invitationId)
    .single();

  if (fetchErr || !invite) {
    return errorResponse("NOT_FOUND", "Staff invitation not found.", requestId);
  }

  if (parsed.data.action === "cancel") {
    if (invite.status !== "pending") {
      return errorResponse("INVALID_TRANSITION", `Cannot cancel invitation in status ${invite.status}.`, requestId);
    }
    await auth.ctx.adminClient
      .from("staff_invitations")
      .update({
        status: "cancelled",
        cancelled_at: new Date().toISOString(),
        cancelled_by: auth.ctx.userId,
      })
      .eq("id", invite.id);

    await auth.ctx.adminClient.from("audit_logs").insert({
      request_id: requestId,
      actor_id: auth.ctx.userId,
      actor_role: auth.ctx.roles[0]?.role,
      action: "cancel_staff_invitation",
      resource_type: "staff_invitations",
      resource_id: invite.id,
      outcome: "success",
    });

    return jsonResponse({ invitation_id: invite.id, status: "cancelled" }, 200, requestId);
  }

  if (invite.status !== "pending" && invite.status !== "expired") {
    return errorResponse("INVALID_TRANSITION", `Cannot resend invitation in status ${invite.status}.`, requestId);
  }

  const rawBytes = new Uint8Array(32);
  crypto.getRandomValues(rawBytes);
  const rawToken = Array.from(rawBytes)
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
  const tokenHash = await sha256Hex(rawToken);
  const expiresAt = new Date(Date.now() + parsed.data.expiresInHours * 3600 * 1000).toISOString();

  await auth.ctx.adminClient
    .from("staff_invitations")
    .update({
      status: "pending",
      token_hash: tokenHash,
      expires_at: expiresAt,
      resend_count: (invite.resend_count ?? 0) + 1,
      last_sent_at: new Date().toISOString(),
    })
    .eq("id", invite.id);

  await auth.ctx.adminClient.from("audit_logs").insert({
    request_id: requestId,
    actor_id: auth.ctx.userId,
    actor_role: auth.ctx.roles[0]?.role,
    action: "resend_staff_invitation",
    resource_type: "staff_invitations",
    resource_id: invite.id,
    outcome: "success",
  });

  return jsonResponse(
    {
      invitation_id: invite.id,
      status: "pending",
      expires_at: expiresAt,
      one_time_invite_token: rawToken,
    },
    200,
    requestId
  );
});
