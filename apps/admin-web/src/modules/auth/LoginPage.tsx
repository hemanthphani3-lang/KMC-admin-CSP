import React, { useState } from "react";
import { useForm } from "react-hook-form";
import { zodResolver } from "@hookform/resolvers/zod";
import { z } from "zod";
import { ShieldAlert, ShieldCheck } from "lucide-react";
import { getSupabaseClient } from "@/lib/supabase";
import { useAdminAuth } from "./AuthContext";
import { Alert, Button, Card, CardContent, CardHeader, CardTitle, Input } from "@/components/ui/primitives";

const loginSchema = z.object({
  email: z.string().email("Enter a valid official email address."),
  password: z.string().min(8, "Password must be at least 8 characters."),
});

const resetSchema = z.object({
  email: z.string().email("Enter your registered official email."),
});

export function LoginPage() {
  const auth = useAdminAuth();
  const [mode, setMode] = useState<"login" | "reset">("login");
  const [serverError, setServerError] = useState<string | null>(null);
  const [infoMsg, setInfoMsg] = useState<string | null>(null);
  const [mfaCode, setMfaCode] = useState("");

  const loginForm = useForm<z.infer<typeof loginSchema>>({
    resolver: zodResolver(loginSchema),
    defaultValues: { email: "", password: "" },
  });

  const resetForm = useForm<z.infer<typeof resetSchema>>({
    resolver: zodResolver(resetSchema),
    defaultValues: { email: "" },
  });

  const handleLogin = loginForm.handleSubmit(async (values) => {
    setServerError(null);
    const { error } = await getSupabaseClient().auth.signInWithPassword({
      email: values.email,
      password: values.password,
    });
    if (error) {
      setServerError(error.message);
      return;
    }
    await auth.refreshAuth();
  });

  const handlePasswordReset = resetForm.handleSubmit(async (values) => {
    setServerError(null);
    setInfoMsg(null);
    const { error } = await getSupabaseClient().auth.resetPasswordForEmail(values.email, {
      redirectTo: `${window.location.origin}/auth/reset-confirm`,
    });
    if (error) {
      setServerError(error.message);
      return;
    }
    setInfoMsg("If this municipal account exists, a password recovery link has been sent.");
  });

  const handleMfaVerify = async (e: React.FormEvent) => {
    e.preventDefault();
    setServerError(null);
    const supabase = getSupabaseClient();
    const { data: factors, error: factorErr } = await supabase.auth.mfa.listFactors();
    const totp = factors?.totp?.[0];
    if (factorErr || !totp) {
      setServerError("No active TOTP factor found.");
      return;
    }
    const { data: challenge, error: chErr } = await supabase.auth.mfa.challenge({
      factorId: totp.id,
    });
    if (chErr || !challenge) {
      setServerError(chErr?.message ?? "MFA challenge failed.");
      return;
    }
    const { error: verErr } = await supabase.auth.mfa.verify({
      factorId: totp.id,
      challengeId: challenge.id,
      code: mfaCode.trim(),
    });
    if (verErr) {
      setServerError(verErr.message);
      return;
    }
    await auth.refreshAuth();
  };

  if (auth.status === "unconfigured") {
    return (
      <div className="flex min-h-screen items-center justify-center bg-slate-50 p-6">
        <Card className="w-full max-w-lg">
          <CardHeader>
            <CardTitle>Supabase Configuration Required</CardTitle>
          </CardHeader>
          <CardContent className="space-y-3 text-sm text-slate-600">
            <Alert variant="warning" title="Environment variables missing">
              Configure <code>VITE_SUPABASE_URL</code> and <code>VITE_SUPABASE_PUBLISHABLE_KEY</code> in{" "}
              <code>.env.local</code> before launching the Admin Operations Portal.
            </Alert>
          </CardContent>
        </Card>
      </div>
    );
  }

  if (auth.status === "unauthorized") {
    return (
      <div className="flex min-h-screen items-center justify-center bg-slate-50 p-6">
        <Card className="w-full max-w-md">
          <CardHeader className="flex flex-row items-center gap-2">
            <ShieldAlert className="h-5 w-5 text-rose-700" />
            <CardTitle>Administrative Access Denied</CardTitle>
          </CardHeader>
          <CardContent className="space-y-4">
            <Alert variant="error">
              {auth.errorMessage ?? "This account is not permitted to access the KMC Admin Portal."}
            </Alert>
            <Button variant="outline" className="w-full" onClick={() => void auth.signOut()}>
              Sign out
            </Button>
          </CardContent>
        </Card>
      </div>
    );
  }

  if (auth.status === "mfa_required") {
    return (
      <div className="flex min-h-screen items-center justify-center bg-slate-50 p-6">
        <Card className="w-full max-w-md">
          <CardHeader className="flex flex-row items-center gap-2">
            <ShieldCheck className="h-5 w-5 text-civic-700" />
            <CardTitle>Two-Factor Authentication Required</CardTitle>
          </CardHeader>
          <CardContent>
            <form onSubmit={handleMfaVerify} className="space-y-4">
              {serverError && <Alert variant="error">{serverError}</Alert>}
              <div>
                <label htmlFor="mfa-code" className="mb-1 block text-xs font-medium text-slate-700">
                  Authenticator 6-Digit Code
                </label>
                <Input
                  id="mfa-code"
                  inputMode="numeric"
                  maxLength={6}
                  value={mfaCode}
                  onChange={(e) => setMfaCode(e.target.value)}
                  placeholder="123456"
                  required
                />
              </div>
              <div className="flex gap-2">
                <Button type="submit" className="flex-1">
                  Verify MFA
                </Button>
                <Button variant="outline" onClick={() => void auth.signOut()}>
                  Cancel
                </Button>
              </div>
            </form>
          </CardContent>
        </Card>
      </div>
    );
  }

  return (
    <div className="flex min-h-screen flex-col bg-[#f3f5f8]">
      <header className="border-b-4 border-b-[#c26d10] bg-[#0f2d52] text-white">
        <div className="mx-auto flex max-w-5xl flex-wrap items-center justify-between gap-4 px-6 py-4">
          <div className="flex items-center gap-3.5">
            <img
              src="/assets/branding/admin-portal-logo.png"
              alt="Klean Kakinada Admin Portal logo"
              className="h-14 w-14 rounded-lg border border-white/30 bg-white object-contain p-0.5"
            />
            <img
              src="/assets/branding/ap-govt-logo.jpg"
              alt="Government of Andhra Pradesh emblem"
              className="h-11 w-11 rounded-full border border-white/30 bg-white object-contain p-0.5"
            />
            <img
              src="/assets/branding/kmc-logo.jpg"
              alt="Kakinada Municipal Corporation crest"
              className="h-11 w-11 rounded-full border border-white/30 bg-white object-contain p-0.5"
            />
            <div>
              <p className="text-[11px] font-semibold uppercase tracking-widest text-amber-300">
                Municipal Administration &amp; Urban Sanitation Domain
              </p>
              <h1 className="text-lg font-bold tracking-tight text-white">
                Klean Kakinada — Administration &amp; GIS Operations Portal
              </h1>
              <p className="text-xs text-slate-200">
                Kakinada Municipal Corporation Use Case · Community Service Project
              </p>
            </div>
          </div>
          <img
            src="/assets/branding/kakinada-smart-city-logo.jpg"
            alt="Kakinada Smart City logo"
            className="h-12 w-16 rounded-[5px] border border-white/30 bg-white object-contain p-1"
          />
        </div>
      </header>

      <main className="flex flex-1 items-center justify-center p-6">
        <div className="w-full max-w-md space-y-4">
          <Card className="border-t-4 border-t-[#0f2d52]">
            <CardHeader>
              <CardTitle>{mode === "login" ? "Sign in to Operations" : "Password Recovery"}</CardTitle>
            </CardHeader>
            <CardContent>
              {serverError && (
                <Alert variant="error" className="mb-4">
                  {serverError}
                </Alert>
              )}
              {infoMsg && (
                <Alert variant="success" className="mb-4">
                  {infoMsg}
                </Alert>
              )}

              {mode === "login" ? (
                <form onSubmit={handleLogin} className="space-y-4">
                  <div>
                    <label htmlFor="email" className="mb-1 block text-xs font-semibold text-slate-700">
                      Official Email
                    </label>
                    <Input
                      id="email"
                      type="email"
                      autoComplete="email"
                      placeholder="officer@kmc.example"
                      {...loginForm.register("email")}
                    />
                    {loginForm.formState.errors.email && (
                      <p className="mt-1 text-xs text-rose-700">
                        {loginForm.formState.errors.email.message}
                      </p>
                    )}
                  </div>
                  <div>
                    <label htmlFor="password" className="mb-1 block text-xs font-semibold text-slate-700">
                      Password
                    </label>
                    <Input
                      id="password"
                      type="password"
                      autoComplete="current-password"
                      {...loginForm.register("password")}
                    />
                    {loginForm.formState.errors.password && (
                      <p className="mt-1 text-xs text-rose-700">
                        {loginForm.formState.errors.password.message}
                      </p>
                    )}
                  </div>
                  <Button type="submit" className="w-full" disabled={loginForm.formState.isSubmitting}>
                    {loginForm.formState.isSubmitting ? "Verifying session..." : "Sign in"}
                  </Button>
                  <div className="flex items-center justify-between pt-1">
                    <span className="text-[11px] text-slate-500">Role verified via Supabase RLS</span>
                    <button
                      type="button"
                      onClick={() => {
                        setServerError(null);
                        setMode("reset");
                      }}
                      className="text-xs font-medium text-[#0f2d52] hover:underline"
                    >
                      Forgot password?
                    </button>
                  </div>
                </form>
              ) : (
                <form onSubmit={handlePasswordReset} className="space-y-4">
                  <div>
                    <label htmlFor="reset-email" className="mb-1 block text-xs font-semibold text-slate-700">
                      Official Email
                    </label>
                    <Input id="reset-email" type="email" {...resetForm.register("email")} />
                    {resetForm.formState.errors.email && (
                      <p className="mt-1 text-xs text-rose-700">
                        {resetForm.formState.errors.email.message}
                      </p>
                    )}
                  </div>
                  <Button type="submit" className="w-full" disabled={resetForm.formState.isSubmitting}>
                    Send recovery email
                  </Button>
                  <button
                    type="button"
                    onClick={() => {
                      setServerError(null);
                      setMode("login");
                    }}
                    className="block w-full text-center text-xs font-medium text-slate-600 hover:underline"
                  >
                    Back to sign in
                  </button>
                </form>
              )}
            </CardContent>
          </Card>

          <Alert variant="info" title="Authorized Personnel Notice">
            <p className="text-xs leading-relaxed text-slate-700">
              Restricted to provisioned officers and supervisors. Public registration is disabled,
              and all sign-in and operational state transitions are audit-logged. Not an official
              KMC system without formal deployment authorization.
            </p>
          </Alert>
        </div>
      </main>
    </div>
  );
}
