export const API_ERROR_CODES = {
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
} as const;

export type ApiErrorCode = keyof typeof API_ERROR_CODES;

export interface ApiErrorEnvelope {
  readonly error: {
    readonly code: ApiErrorCode;
    readonly message: string;
    readonly request_id: string;
    readonly details?: Record<string, unknown>;
  };
}

export function httpStatusForErrorCode(code: ApiErrorCode): number {
  return API_ERROR_CODES[code];
}
