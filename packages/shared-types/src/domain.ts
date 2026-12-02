export const NOTIFICATION_CHANNELS = [
  "in_app",
  "email",
  "apns",
  "unified_push",
] as const;
export type NotificationChannel = (typeof NOTIFICATION_CHANNELS)[number];

export const OUTBOX_STATUSES = [
  "pending",
  "processing",
  "delivered",
  "failed",
  "dead_letter",
] as const;
export type OutboxStatus = (typeof OUTBOX_STATUSES)[number];

export const EVIDENCE_PHASES = [
  "before",
  "during",
  "after",
  "rework_after",
] as const;
export type EvidencePhase = (typeof EVIDENCE_PHASES)[number];

export const SYNC_OPERATION_TYPES = [
  "start_assignment",
  "upload_evidence_meta",
  "submit_checklist",
  "submit_cleanup",
] as const;
export type SyncOperationType = (typeof SYNC_OPERATION_TYPES)[number];

export const SYNC_OPERATION_STATUSES = [
  "accepted",
  "duplicate_noop",
  "rejected_stale_assignment",
  "rejected_conflict",
  "rejected_unauthorized",
  "failed",
] as const;
export type SyncOperationStatus = (typeof SYNC_OPERATION_STATUSES)[number];

export interface GeoPoint {
  readonly latitude: number;
  readonly longitude: number;
}

export interface OperationalKpis {
  readonly totalReports: number;
  readonly verifiedReports: number;
  readonly resolutionRate: number | null;
  readonly medianResolutionMinutes: number | null;
  readonly p90ResolutionMinutes: number | null;
  readonly overdueReports: number;
  readonly reopenedRate: number | null;
  readonly reworkRate: number | null;
  readonly medianAssignmentToStartMinutes: number | null;
  readonly medianCompletionToVerificationMinutes: number | null;
  readonly repeatHotspotRate: number | null;
  readonly windowStart: string;
  readonly windowEnd: string;
  readonly dataFreshnessAt: string;
}
