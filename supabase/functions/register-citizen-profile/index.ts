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
import { parseJsonBody } from "../_shared/validation.ts";

const registerProfileSchema = z.object({
  fullName: z.string().trim().min(2).max(150),
  preferredLocale: z.enum(["en", "te"]).default("en"),
  acceptedTermsVersion: z.string().trim().min(1).max(32),
  acceptedPrivacyVersion: z.string().trim().min(1).max(32),
});

Deno.serve(async (req) => {
  const preflight = handlePreflight(req);
  if (preflight) return preflight;

  const requestId = getRequestId(req);
  if (req.method !== "POST") {
    return errorResponse("VALIDATION_ERROR", "Method not allowed.", requestId);
  }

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

  const bodyResult = await parseJsonBody(req, registerProfileSchema);
  if (!bodyResult.ok) {
    return errorResponse("VALIDATION_ERROR", bodyResult.message, requestId, {
      issues: bodyResult.issues,
    });
  }

  const admin = createAdminClient();
  const user = userData.user;
  const accountStatus = user.email_confirmed_at ? "active" : "pending_verification";

  const { error: profErr } = await admin.from("profiles").upsert(
    {
      id: user.id,
      full_name: bodyResult.data.fullName,
      email: (user.email ?? `${user.id}@unknown.local`).toLowerCase(),
      preferred_locale: bodyResult.data.preferredLocale,
      account_status: accountStatus,
    },
    { onConflict: "id" }
  );

  if (profErr) {
    logStructured("error", { request_id: requestId, fn: "register-citizen-profile", error: profErr.message });
    return errorResponse("INTERNAL_ERROR", "Failed to save citizen profile.", requestId);
  }

  // Strictly assign citizen role server-side; ignore any client-supplied role metadata.
  const { error: roleErr } = await admin.from("user_roles").upsert(
    {
      user_id: user.id,
      role: "citizen",
      ward_id: null,
      team_id: null,
      is_active: true,
    },
    { onConflict: "user_id,role,COALESCE(ward_id, '00000000-0000-0000-0000-000000000000'::uuid),COALESCE(team_id, '00000000-0000-0000-0000-000000000000'::uuid)", ignoreDuplicates: true }
  );
  if (roleErr) {
    // Fallback insert if functional unique index isn't targeted by PostgREST onConflict
    await admin
      .from("user_roles")
      .insert({ user_id: user.id, role: "citizen", is_active: true })
      .select()
      .maybeSingle();
  }

  const nowIso = new Date().toISOString();
  await admin.from("consent_records").insert([
    {
      user_id: user.id,
      consent_type: "terms_of_service",
      policy_version: bodyResult.data.acceptedTermsVersion,
      granted: true,
      granted_at: nowIso,
      locale: bodyResult.data.preferredLocale,
    },
    {
      user_id: user.id,
      consent_type: "privacy_notice",
      policy_version: bodyResult.data.acceptedPrivacyVersion,
      granted: true,
      granted_at: nowIso,
      locale: bodyResult.data.preferredLocale,
    },
  ]);

  await admin.from("audit_logs").insert({
    request_id: requestId,
    actor_id: user.id,
    actor_role: "citizen",
    action: "register_citizen_profile",
    resource_type: "profiles",
    resource_id: user.id,
    outcome: "success",
    after_state: { account_status: accountStatus, role: "citizen" },
  });

  logStructured("info", { request_id: requestId, fn: "register-citizen-profile", user_id: user.id });
  return jsonResponse({ user_id: user.id, role: "citizen", account_status: accountStatus }, 200, requestId);
});
