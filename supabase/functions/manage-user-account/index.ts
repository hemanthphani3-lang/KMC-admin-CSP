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

const manageUserSchema = z.object({
  targetUserId: uuidSchema,
  action: z.enum(["suspend", "activate", "deactivate", "revoke_sessions", "transfer_ward"]),
  reason: z.string().trim().min(5).max(500),
  newWardId: uuidSchema.optional(),
  newTeamId: uuidSchema.optional(),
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

  const parsed = await parseJsonBody(req, manageUserSchema);
  if (!parsed.ok) {
    return errorResponse("VALIDATION_ERROR", parsed.message, requestId, { issues: parsed.issues });
  }

  const { targetUserId, action, reason, newWardId, newTeamId } = parsed.data;
  if (targetUserId === auth.ctx.userId && (action === "suspend" || action === "deactivate")) {
    return errorResponse("VALIDATION_ERROR", "Administrators cannot suspend or deactivate themselves.", requestId);
  }

  const { data: targetRoles } = await auth.ctx.adminClient
    .from("user_roles")
    .select("id, role, ward_id, team_id")
    .eq("user_id", targetUserId)
    .eq("is_active", true)
    .is("revoked_at", null);

  const callerIsSuperAdmin = auth.ctx.roles.some((r) => r.role === "super_admin");
  const targetIsSuperAdmin = (targetRoles ?? []).some((r) => r.role === "super_admin");
  if (targetIsSuperAdmin && !callerIsSuperAdmin) {
    return errorResponse("FORBIDDEN_ROLE", "Only super_admin may modify a super_admin account.", requestId);
  }

  if (action === "suspend" || action === "deactivate") {
    const newStatus = action === "suspend" ? "suspended" : "deactivated";
    await auth.ctx.adminClient
      .from("profiles")
      .update({
        account_status: newStatus,
        suspension_reason: reason,
        suspended_at: new Date().toISOString(),
        suspended_by: auth.ctx.userId,
      })
      .eq("id", targetUserId);

    await auth.ctx.adminClient.auth.admin.signOut(targetUserId, "global");
  } else if (action === "activate") {
    await auth.ctx.adminClient
      .from("profiles")
      .update({
        account_status: "active",
        suspension_reason: null,
        suspended_at: null,
        suspended_by: null,
      })
      .eq("id", targetUserId);
  } else if (action === "revoke_sessions") {
    await auth.ctx.adminClient.auth.admin.signOut(targetUserId, "global");
  } else if (action === "transfer_ward") {
    if (!newWardId) {
      return errorResponse("VALIDATION_ERROR", "newWardId is required for transfer_ward.", requestId);
    }
    await auth.ctx.adminClient
      .from("user_roles")
      .update({
        ward_id: newWardId,
        team_id: newTeamId ?? null,
      })
      .eq("user_id", targetUserId)
      .eq("is_active", true)
      .in("role", ["ward_officer", "supervisor", "sanitation_worker"]);

    // Revoke active assignments in old ward so transferred worker loses stale tasks
    await auth.ctx.adminClient
      .from("assignments")
      .update({
        is_current: false,
        status: "revoked",
        revoked_at: new Date().toISOString(),
        revoked_reason: `Staff transferred: ${reason}`,
      })
      .eq("assigned_worker_id", targetUserId)
      .eq("is_current", true);
  }

  await auth.ctx.adminClient.from("audit_logs").insert({
    request_id: requestId,
    actor_id: auth.ctx.userId,
    actor_role: auth.ctx.roles[0]?.role,
    action: `manage_user_account:${action}`,
    resource_type: "profiles",
    resource_id: targetUserId,
    outcome: "success",
    after_state: { action, reason, newWardId: newWardId ?? null },
  });

  logStructured("info", { request_id: requestId, fn: "manage-user-account", action, target_user_id: targetUserId });
  return jsonResponse({ ok: true, target_user_id: targetUserId, action }, 200, requestId);
});
