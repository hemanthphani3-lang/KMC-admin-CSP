export interface AdminEnvConfig {
  supabaseUrl: string;
  supabasePublishableKey: string;
  environment: string;
  isConfigured: boolean;
}

export function getAdminEnv(): AdminEnvConfig {
  const supabaseUrl = (import.meta.env.VITE_SUPABASE_URL ?? "").trim();
  const supabasePublishableKey = (import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY ?? "").trim();
  const environment = (import.meta.env.VITE_APP_ENVIRONMENT ?? "development").trim();

  const isConfigured =
    supabaseUrl.startsWith("https://") ||
    supabaseUrl.startsWith("http://localhost") ||
    supabaseUrl.startsWith("http://127.0.0.1");

  return {
    supabaseUrl,
    supabasePublishableKey,
    environment,
    isConfigured: Boolean(isConfigured && supabasePublishableKey.length > 10 && !supabasePublishableKey.includes("replace_me")),
  };
}
