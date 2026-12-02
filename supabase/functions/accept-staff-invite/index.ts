import { z } from "https://esm.sh/zod@3.25.0";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";
import {
  errorResponse,
  getRequestId,
  handlePreflight,
  jsonResponse,
  logStructured,
} from "../_shared/http.ts";
import { createAdminClient } from "../_shared/auth.ts";
import { parseJsonBody, sha256Hex } from "../_shared/validation.ts";

const acceptInviteSchema = z.object({
  inviteToken: z.string().trim().min(24).max(256),
  preferredLocale: z.enum(["en", "te"]).default("en"),
});

Deno.serve(async (req) => {
  const preflight = handlePreflight(req);
  if (preflight) return preflight;

  const requestId = getRequestId(req);
  const authHeader = req.headers.get("Authorization");
  if (!authHeader?.startsWith("Bearer ")) {
    return errorResponse("UNAUTHENTICATED", "Missing bearer token.", requestId);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
  const anonOrPub =
    Deno.env.get("SUPABASE_ANON_KEY") ?? Deno.env.get("SUPABASE_PUBLISHABLE_KEY") ?? "";
  const userClient = createClient(supabaseUrl, anonOrPub, {
    global: { headers: { Authorization: authHeader } },
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const { data: userData, error: userErr } = await userClient.auth.getUser();
  if (userErr || !userData.user) {
    return errorResponse("UNAUTHENTICATED", "Invalid session token.", requestId);
  }
  if (!userData.user.email_confirmed_at) {
    return errorResponse("EMAIL_UNVERIFIED", "Email must be verified before activating staff account.", requestId);
  }

  const parsed = await parseJsonBody(req, acceptInviteSchema);
  if (!parsed.ok) {
    return errorResponse("VALIDATION_ERROR", parsed.message, requestId, { issues: parsed.issues });
  }

  const admin = createAdminClient();
  const tokenHash = await sha256Hex(parsed.data.inviteToken);

  const { data: invite, error: invErr } = await admin
    .from("staff_invitations")
    .select("*")
    .eq("token_hash", tokenHash)
    .single();

  if (invErr || !invite) {
    return errorResponse("NOT_FOUND", "Invitation token not found.", requestId);
  }
  if (invite.status !== "pending") {
    return errorResponse("INVITATION_EXPIRED", `Invitation status is ${invite.status}.`, requestId);
  }
  if (new Date(invite.expires_at).getTime() <= Date.now()) {
    await admin.from("staff_invitations").update({ status: "expired" }).eq("id", invite.id);
    return errorResponse("INVITATION_EXPIRED", "Staff invitation has expired.", requestId);
  }

  const userEmail = (userData.user.email ?? "").toLowerCase();
  if (userEmail !== invite.email.toLowerCase()) {
    return errorResponse(
      "FORBIDDEN_ROLE",
      "Authenticated email does not match invited email address.",
      requestId
    );
  }

  // Bind verified user profile and official staff role
  await admin.from("profiles").upsert(
    {
      id: userData.user.id,
      full_name: invite.full_name,
      email: userEmail,
      phone: invite.phone,
      employee_id: invite.employee_id,
      account_status: "active",
      preferred_locale: parsed.data.preferredLocale,
    },
    { onConflict: "id" }
  );

  // Deactivate any default citizen role if present
  await admin
    .from("user_roles")
    .update({
      is_active: false,
      revoked_at: new Date().toISOString(),
      revoke_reason: "Upgraded via verified staff invitation",
    })
    .eq("user_id", userData.user.id)
    .eq("role", "citizen")
    .eq("is_active", true);

  await admin.from("user_roles").insert({
    user_id: userData.user.id,
    role: invite.role,
    ward_id: invite.assigned_ward_id,
    team_id: invite.assigned_team_id,
    is_active: true,
    granted_by: invite.invited_by,
  });

  if (
    invite.assigned_team_id &&
    (invite.role === "sanitation_worker" || invite.role === "supervisor")
  ) {
    await admin.from("team_members").insert({
      team_id: invite.assigned_team_id,
      user_id: userData.user.id,
      member_role: invite.role,
      is_active: true,
      assigned_by: invite.invited_by,
    });
  }

  await admin
    .from("staff_invitations")
    .update({
      status: "accepted",
      accepted_by_user_id: userData.user.id,
      accepted_at: new Date().toISOString(),
    })
    .eq("id", invite.id);

  await admin.from("audit_logs").insert({
    request_id: requestId,
    actor_id: userData.user.id,
    actor_role: invite.role,
    action: "accept_staff_invite",
    resource_type: "staff_invitations",
    resource_id: invite.id,
    outcome: "success",
    after_state: { role: invite.role, ward_id: invite.assigned_ward_id, team_id: invite.assigned_team_id },
  });

  logStructured("info", { request_id: requestId, fn: "accept-staff-invite", user_id: userData.user.id, role: invite.role });
  return jsonResponse(
    {
      accepted: true,
      role: invite.role,
      ward_id: invite.assigned_ward_id,
      team_id: invite.assigned_team_id,
    },
    200,
    requestId
  );
});
