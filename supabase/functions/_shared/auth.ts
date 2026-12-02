import { createClient, type SupabaseClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";

export type AppRole =
  | "super_admin"
  | "commissioner"
  | "sanitation_officer"
  | "ward_officer"
  | "supervisor"
  | "sanitation_worker"
  | "citizen";

export interface AuthenticatedContext {
  userId: string;
  email: string;
  roles: Array<{ role: AppRole; ward_id: string | null; team_id: string | null }>;
  userClient: SupabaseClient;
  adminClient: SupabaseClient;
}

function getRequiredEnv(name: string): string {
  const val = Deno.env.get(name);
  if (!val) {
    throw new Error(`Missing required environment variable: ${name}`);
  }
  return val;
}

export function createAdminClient(): SupabaseClient {
  return createClient(
    getRequiredEnv("SUPABASE_URL"),
    getRequiredEnv("SUPABASE_SERVICE_ROLE_KEY"),
    { auth: { persistSession: false, autoRefreshToken: false } }
  );
}

export async function requireAuthenticatedContext(
  req: Request,
  allowedRoles?: AppRole[]
): Promise<
  | { ok: true; ctx: AuthenticatedContext }
  | { ok: false; code: "UNAUTHENTICATED" | "EMAIL_UNVERIFIED" | "ACCOUNT_SUSPENDED" | "FORBIDDEN_ROLE"; message: string }
> {
  const authHeader = req.headers.get("Authorization");
  if (!authHeader?.startsWith("Bearer ")) {
    return { ok: false, code: "UNAUTHENTICATED", message: "Missing bearer token." };
  }

  const supabaseUrl = getRequiredEnv("SUPABASE_URL");
  const anonOrPublishable =
    Deno.env.get("SUPABASE_ANON_KEY") ?? Deno.env.get("SUPABASE_PUBLISHABLE_KEY");
  if (!anonOrPublishable) {
    throw new Error("Missing SUPABASE_ANON_KEY or SUPABASE_PUBLISHABLE_KEY");
  }

  const userClient = createClient(supabaseUrl, anonOrPublishable, {
    global: { headers: { Authorization: authHeader } },
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const { data: userData, error: userErr } = await userClient.auth.getUser();
  if (userErr || !userData.user) {
    return { ok: false, code: "UNAUTHENTICATED", message: "Invalid or expired session token." };
  }

  if (!userData.user.email_confirmed_at) {
    return {
      ok: false,
      code: "EMAIL_UNVERIFIED",
      message: "Email verification is required before performing this action.",
    };
  }

  const adminClient = createAdminClient();
  const { data: profile, error: profErr } = await adminClient
    .from("profiles")
    .select("account_status, deleted_at")
    .eq("id", userData.user.id)
    .single();

  if (profErr || !profile || profile.deleted_at !== null || profile.account_status !== "active") {
    return {
      ok: false,
      code: "ACCOUNT_SUSPENDED",
      message: "Account is not active.",
    };
  }

  const { data: roleRows, error: roleErr } = await adminClient
    .from("user_roles")
    .select("role, ward_id, team_id")
    .eq("user_id", userData.user.id)
    .eq("is_active", true)
    .is("revoked_at", null);

  if (roleErr || !roleRows || roleRows.length === 0) {
    return { ok: false, code: "FORBIDDEN_ROLE", message: "No active role assigned." };
  }

  const roles = roleRows as Array<{ role: AppRole; ward_id: string | null; team_id: string | null }>;
  if (allowedRoles && !roles.some((r) => allowedRoles.includes(r.role))) {
    return {
      ok: false,
      code: "FORBIDDEN_ROLE",
      message: "Caller lacks required role for this operation.",
    };
  }

  return {
    ok: true,
    ctx: {
      userId: userData.user.id,
      email: userData.user.email ?? "",
      roles,
      userClient,
      adminClient,
    },
  };
}

export function requireCronSecret(req: Request): boolean {
  const expected = Deno.env.get("INTERNAL_CRON_SECRET");
  if (!expected) return false;
  const provided = req.headers.get("x-cron-secret");
  return provided === expected;
}
