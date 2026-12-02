import React, { createContext, useCallback, useContext, useEffect, useState } from "react";
import type { Session } from "@supabase/supabase-js";
import { isAdminPortalRole, type AccountStatus, type AppRole } from "@kmc/shared-types";
import { getSupabaseClient } from "@/lib/supabase";
import { getAdminEnv } from "@/lib/env";

export interface RoleAssignment {
  role: AppRole;
  ward_id: string | null;
  team_id: string | null;
}

export interface AdminAuthState {
  status: "loading" | "unconfigured" | "unauthenticated" | "unauthorized" | "mfa_required" | "authenticated";
  session: Session | null;
  userId: string | null;
  email: string | null;
  fullName: string | null;
  accountStatus: AccountStatus | null;
  roles: RoleAssignment[];
  primaryRole: AppRole | null;
  wardIds: string[];
  isCitywide: boolean;
  errorMessage: string | null;
  refreshAuth: () => Promise<void>;
  signOut: () => Promise<void>;
}

const AuthContext = createContext<AdminAuthState | null>(null);

const ROLE_PRECEDENCE: AppRole[] = [
  "super_admin",
  "commissioner",
  "sanitation_officer",
  "ward_officer",
  "supervisor",
  "sanitation_worker",
  "citizen",
];

function pickPrimaryRole(roles: RoleAssignment[]): AppRole | null {
  for (const candidate of ROLE_PRECEDENCE) {
    if (roles.some((r) => r.role === candidate)) {
      return candidate;
    }
  }
  return null;
}

export function AuthProvider({ children }: { children: React.ReactNode }) {
  const env = getAdminEnv();
  const [state, setState] = useState<Omit<AdminAuthState, "refreshAuth" | "signOut">>({
    status: env.isConfigured ? "loading" : "unconfigured",
    session: null,
    userId: null,
    email: null,
    fullName: null,
    accountStatus: null,
    roles: [],
    primaryRole: null,
    wardIds: [],
    isCitywide: false,
    errorMessage: null,
  });

  const resolveSessionAuth = useCallback(async (session: Session | null) => {
    if (!env.isConfigured) {
      setState((prev) => ({ ...prev, status: "unconfigured" }));
      return;
    }
    if (!session) {
      setState({
        status: "unauthenticated",
        session: null,
        userId: null,
        email: null,
        fullName: null,
        accountStatus: null,
        roles: [],
        primaryRole: null,
        wardIds: [],
        isCitywide: false,
        errorMessage: null,
      });
      return;
    }

    const supabase = getSupabaseClient();
    const userId = session.user.id;

    // Check AAL/MFA status when enrolled
    const { data: aalData } = await supabase.auth.mfa.getAuthenticatorAssuranceLevel();
    if (aalData && aalData.nextLevel === "aal2" && aalData.currentLevel !== "aal2") {
      setState({
        status: "mfa_required",
        session,
        userId,
        email: session.user.email ?? null,
        fullName: null,
        accountStatus: null,
        roles: [],
        primaryRole: null,
        wardIds: [],
        isCitywide: false,
        errorMessage: null,
      });
      return;
    }

    // Authoritative DB check of profile status & active roles (never trust JWT metadata)
    const [{ data: profile, error: profErr }, { data: roleRows, error: roleErr }] = await Promise.all([
      supabase
        .from("profiles")
        .select("full_name, email, account_status, deleted_at")
        .eq("id", userId)
        .single(),
      supabase
        .from("user_roles")
        .select("role, ward_id, team_id")
        .eq("user_id", userId)
        .eq("is_active", true)
        .is("revoked_at", null),
    ]);

    if (profErr || roleErr || !profile) {
      const dbError = profErr ?? roleErr;
      const detail = dbError
        ? ` (${[dbError.code, dbError.message].filter(Boolean).join(": ")})`
        : " (profile record missing)";
      setState({
        status: "unauthorized",
        session,
        userId,
        email: session.user.email ?? null,
        fullName: null,
        accountStatus: null,
        roles: [],
        primaryRole: null,
        wardIds: [],
        isCitywide: false,
        errorMessage: `Unable to verify municipal profile authorization${detail}.`,
      });
      return;
    }

    if (profile.deleted_at !== null || profile.account_status !== "active") {
      setState({
        status: "unauthorized",
        session,
        userId,
        email: profile.email,
        fullName: profile.full_name,
        accountStatus: profile.account_status as AccountStatus,
        roles: [],
        primaryRole: null,
        wardIds: [],
        isCitywide: false,
        errorMessage: `Account status is ${profile.account_status}. Administrative access is denied.`,
      });
      return;
    }

    const roles = (roleRows ?? []) as RoleAssignment[];
    const portalRoles = roles.filter((r) => isAdminPortalRole(r.role));
    if (portalRoles.length === 0) {
      setState({
        status: "unauthorized",
        session,
        userId,
        email: profile.email,
        fullName: profile.full_name,
        accountStatus: "active",
        roles,
        primaryRole: pickPrimaryRole(roles),
        wardIds: [],
        isCitywide: false,
        errorMessage: "Your role is not authorized to access the KMC Admin Portal.",
      });
      return;
    }

    const primaryRole = pickPrimaryRole(portalRoles);
    const isCitywide = portalRoles.some((r) =>
      ["super_admin", "commissioner", "sanitation_officer"].includes(r.role)
    );
    const wardIds = Array.from(
      new Set(portalRoles.map((r) => r.ward_id).filter((w): w is string => Boolean(w)))
    );

    setState({
      status: "authenticated",
      session,
      userId,
      email: profile.email,
      fullName: profile.full_name,
      accountStatus: "active",
      roles: portalRoles,
      primaryRole,
      wardIds,
      isCitywide,
      errorMessage: null,
    });
  }, [env.isConfigured]);

  const refreshAuth = useCallback(async () => {
    if (!env.isConfigured) return;
    const supabase = getSupabaseClient();
    const {
      data: { session },
    } = await supabase.auth.getSession();
    await resolveSessionAuth(session);
  }, [env.isConfigured, resolveSessionAuth]);

  const signOut = useCallback(async () => {
    if (env.isConfigured) {
      await getSupabaseClient().auth.signOut();
    }
    await resolveSessionAuth(null);
  }, [env.isConfigured, resolveSessionAuth]);

  useEffect(() => {
    if (!env.isConfigured) return;
    const supabase = getSupabaseClient();
    void refreshAuth();

    const {
      data: { subscription },
    } = supabase.auth.onAuthStateChange((_event, session) => {
      void resolveSessionAuth(session);
    });
    return () => subscription.unsubscribe();
  }, [env.isConfigured, refreshAuth, resolveSessionAuth]);

  return (
    <AuthContext.Provider value={{ ...state, refreshAuth, signOut }}>
      {children}
    </AuthContext.Provider>
  );
}

export function useAdminAuth(): AdminAuthState {
  const ctx = useContext(AuthContext);
  if (!ctx) {
    throw new Error("useAdminAuth must be used inside AuthProvider");
  }
  return ctx;
}
