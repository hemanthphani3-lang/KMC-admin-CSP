import { z } from "https://esm.sh/zod@3.25.0";
import {
  errorResponse,
  getRequestId,
  handlePreflight,
  jsonResponse,
  logStructured,
} from "../_shared/http.ts";
import { requireAuthenticatedContext, type AppRole } from "../_shared/auth.ts";
import { parseJsonBody, sha256Hex, uuidSchema } from "../_shared/validation.ts";

const STAFF_ROLES: readonly [AppRole, ...AppRole[]] = [
  "super_admin",
  "commissioner",
  "sanitation_officer",
  "ward_officer",
  "supervisor",
  "sanitation_worker",
];

const provisionInviteSchema = z.object({
  fullName: z.string().trim().min(2).max(150),
  email: z.string().trim().email().max(255),
  phone: z.string().trim().min(8).max(20),
  employeeId: z.string().trim().min(2).max(64),
  role: z.enum(STAFF_ROLES),
  assignedWardId: uuidSchema.optional(),
  assignedTeamId: uuidSchema.optional(),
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

  const parsed = await parseJsonBody(req, provisionInviteSchema);
  if (!parsed.ok) {
    return errorResponse("VALIDATION_ERROR", parsed.message, requestId, { issues: parsed.issues });
  }

  const callerRoles = new Set(auth.ctx.roles.map((r) => r.role));
  const targetRole = parsed.data.role;

  // Privilege hierarchy guard: only super_admin can invite super_admin/commissioner/sanitation_officer
  if (targetRole === "super_admin" && !callerRoles.has("super_admin")) {
    return errorResponse("FORBIDDEN_ROLE", "Only super_admin can invite super_admin.", requestId);
  }
  if (
    (targetRole === "commissioner" || targetRole === "sanitation_officer") &&
    !callerRoles.has("super_admin") &&
    !callerRoles.has("commissioner")
  ) {
    return errorResponse("FORBIDDEN_ROLE", "Insufficient privilege to provision senior officer.", requestId);
  }

  const rawTokenBytes = new Uint8Array(32);
  crypto.getRandomValues(rawTokenBytes);
  const rawToken = Array.from(rawTokenBytes)
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
  const tokenHash = await sha256Hex(rawToken);
  const expiresAt = new Date(Date.now() + parsed.data.expiresInHours * 3600 * 1000).toISOString();

  const { data: invite, error: invErr } = await auth.ctx.adminClient
    .from("staff_invitations")
    .insert({
      full_name: parsed.data.fullName,
      email: parsed.data.email.toLowerCase(),
      phone: parsed.data.phone,
      employee_id: parsed.data.employeeId,
      role: targetRole,
      assigned_ward_id: parsed.data.assignedWardId ?? null,
      assigned_team_id: parsed.data.assignedTeamId ?? null,
      status: "pending",
      token_hash: tokenHash,
      invited_by: auth.ctx.userId,
      expires_at: expiresAt,
    })
    .select("id, email, role, status, expires_at")
    .single();

  if (invErr || !invite) {
    logStructured("error", { request_id: requestId, fn: "provision-staff-invite", error: invErr?.message });
    return errorResponse("INTERNAL_ERROR", "Could not create staff invitation.", requestId);
  }

  await auth.ctx.adminClient.from("audit_logs").insert({
    request_id: requestId,
    actor_id: auth.ctx.userId,
    actor_role: auth.ctx.roles[0]?.role,
    action: "provision_staff_invite",
    resource_type: "staff_invitations",
    resource_id: invite.id,
    outcome: "success",
    after_state: { email: invite.email, role: invite.role, ward_id: parsed.data.assignedWardId ?? null },
  });

  logStructured("info", { request_id: requestId, fn: "provision-staff-invite", invite_id: invite.id });
  return jsonResponse(
    {
      invitation_id: invite.id,
      email: invite.email,
      role: invite.role,
      expires_at: invite.expires_at,
      // Returned once to authorized admin or dispatched via email workflow; never persisted in plaintext.
      one_time_invite_token: rawToken,
    },
    201,
    requestId
  );
});
