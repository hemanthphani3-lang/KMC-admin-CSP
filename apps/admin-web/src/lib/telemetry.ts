export interface TelemetryEvent {
  event_name: string;
  request_id: string;
  actor_role?: string;
  ward_id?: string;
  duration_ms?: number;
  error_code?: string;
}

const SENSITIVE_KEYS = new Set([
  "authorization",
  "apikey",
  "password",
  "token",
  "refresh_token",
  "email",
  "phone",
]);

export function scrubTelemetryMetadata(
  raw: Record<string, unknown>
): Record<string, unknown> {
  const cleaned: Record<string, unknown> = {};
  for (const [key, value] of Object.entries(raw)) {
    if (SENSITIVE_KEYS.has(key.toLowerCase())) {
      cleaned[key] = "[REDACTED]";
    } else {
      cleaned[key] = value;
    }
  }
  return cleaned;
}

export function emitClientTelemetry(event: TelemetryEvent): void {
  if (import.meta.env.DEV) {
    console.info("[KMC Telemetry]", JSON.stringify(event));
  }
}
