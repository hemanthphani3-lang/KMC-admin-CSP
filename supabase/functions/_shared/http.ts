export const CORS_HEADERS: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-request-id",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

export type ErrorCode =
  | "UNAUTHENTICATED"
  | "ACCOUNT_SUSPENDED"
  | "EMAIL_UNVERIFIED"
  | "FORBIDDEN_ROLE"
  | "FORBIDDEN_WARD_SCOPE"
  | "NOT_FOUND"
  | "INVALID_TRANSITION"
  | "STALE_ASSIGNMENT"
  | "VERSION_CONFLICT"
  | "INVITATION_EXPIRED"
  | "VALIDATION_ERROR"
  | "RATE_LIMITED"
  | "STORAGE_UNAVAILABLE"
  | "INTERNAL_ERROR";

const STATUS_MAP: Record<ErrorCode, number> = {
  UNAUTHENTICATED: 401,
  ACCOUNT_SUSPENDED: 403,
  EMAIL_UNVERIFIED: 403,
  FORBIDDEN_ROLE: 403,
  FORBIDDEN_WARD_SCOPE: 403,
  NOT_FOUND: 404,
  INVALID_TRANSITION: 409,
  STALE_ASSIGNMENT: 409,
  VERSION_CONFLICT: 409,
  INVITATION_EXPIRED: 410,
  VALIDATION_ERROR: 422,
  RATE_LIMITED: 429,
  STORAGE_UNAVAILABLE: 503,
  INTERNAL_ERROR: 500,
};

export function getRequestId(req: Request): string {
  const incoming = req.headers.get("x-request-id")?.trim();
  return incoming && incoming.length >= 8 ? incoming : crypto.randomUUID();
}

export function jsonResponse(
  body: unknown,
  status = 200,
  requestId?: string
): Response {
  const headers: Record<string, string> = {
    ...CORS_HEADERS,
    "Content-Type": "application/json",
  };
  if (requestId) {
    headers["X-Request-Id"] = requestId;
  }
  return new Response(JSON.stringify(body), { status, headers });
}

export function errorResponse(
  code: ErrorCode,
  message: string,
  requestId: string,
  details?: Record<string, unknown>
): Response {
  return jsonResponse(
    {
      error: {
        code,
        message,
        request_id: requestId,
        ...(details ? { details } : {}),
      },
    },
    STATUS_MAP[code],
    requestId
  );
}

export function handlePreflight(req: Request): Response | null {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: CORS_HEADERS });
  }
  return null;
}

export function logStructured(
  level: "info" | "warn" | "error",
  payload: Record<string, unknown>
): void {
  const entry = {
    ts: new Date().toISOString(),
    level,
    ...payload,
  };
  if (level === "error") {
    console.error(JSON.stringify(entry));
  } else {
    console.log(JSON.stringify(entry));
  }
}
