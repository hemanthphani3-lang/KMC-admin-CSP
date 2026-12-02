import type { AppRole } from "./roles.js";

export const REPORT_STATUSES = [
  "submitted",
  "under_review",
  "verified",
  "rejected",
  "duplicate",
  "assigned",
  "in_progress",
  "cleanup_submitted",
  "awaiting_verification",
  "rework_required",
  "resolved",
  "reopened",
] as const;

export type ReportStatus = (typeof REPORT_STATUSES)[number];

export const REPORT_PRIORITIES = ["low", "medium", "high", "critical"] as const;
export type ReportPriority = (typeof REPORT_PRIORITIES)[number];

export const LOCATION_SOURCES = [
  "gps",
  "network",
  "manual_pin",
  "admin_corrected",
] as const;
export type LocationSourceType = (typeof LOCATION_SOURCES)[number];

export const BOUNDARY_STATUSES = [
  "unconfirmed",
  "pending_verification",
  "verified_official",
] as const;
export type BoundaryStatusType = (typeof BOUNDARY_STATUSES)[number];

export const BOUNDARY_VERIFICATION_STATUSES = [
  "not_started",
  "researching",
  "draft",
  "needs_review",
  "verified_against_source",
  "municipally_approved",
  "rejected",
  "superseded",
] as const;
export type BoundaryVerificationStatus =
  (typeof BOUNDARY_VERIFICATION_STATUSES)[number];

export const GEOGRAPHY_SOURCE_TYPES = [
  "gazette_notification",
  "kmc_publication",
  "cdma_portal",
  "apsec_notification",
  "survey_map",
  "supporting_reference",
  "manual_digitization",
] as const;
export type GeographySourceType = (typeof GEOGRAPHY_SOURCE_TYPES)[number];

export const GEOGRAPHY_APPROVAL_ACTIONS = [
  "submitted_draft",
  "submitted_for_review",
  "verified_against_source",
  "approved_official",
  "rejected",
  "rolled_back",
  "superseded",
] as const;
export type GeographyApprovalAction =
  (typeof GEOGRAPHY_APPROVAL_ACTIONS)[number];

export const BOUNDARY_CONFIDENCE_LEVELS = [
  "low",
  "medium",
  "high",
  "authoritative",
] as const;
export type BoundaryConfidenceLevel =
  (typeof BOUNDARY_CONFIDENCE_LEVELS)[number];

export const ASSIGNMENT_STATUSES = [
  "active",
  "in_progress",
  "completed_pending_review",
  "rework_required",
  "verified_resolved",
  "revoked",
  "reassigned",
] as const;
export type AssignmentStatusType = (typeof ASSIGNMENT_STATUSES)[number];

export interface TransitionRule {
  readonly from: ReportStatus;
  readonly to: ReportStatus;
  readonly allowedRoles: readonly AppRole[];
  readonly requiresReason: boolean;
  readonly requiresCanonicalReport?: boolean;
}

export const ALLOWED_REPORT_TRANSITIONS: readonly TransitionRule[] = [
  {
    from: "submitted",
    to: "under_review",
    allowedRoles: ["super_admin", "commissioner", "sanitation_officer", "ward_officer"],
    requiresReason: false,
  },
  {
    from: "under_review",
    to: "verified",
    allowedRoles: ["super_admin", "commissioner", "sanitation_officer", "ward_officer"],
    requiresReason: false,
  },
  {
    from: "under_review",
    to: "rejected",
    allowedRoles: ["super_admin", "commissioner", "sanitation_officer", "ward_officer"],
    requiresReason: true,
  },
  {
    from: "verified",
    to: "assigned",
    allowedRoles: [
      "super_admin",
      "commissioner",
      "sanitation_officer",
      "ward_officer",
      "supervisor",
    ],
    requiresReason: false,
  },
  {
    from: "verified",
    to: "duplicate",
    allowedRoles: ["super_admin", "commissioner", "sanitation_officer", "ward_officer"],
    requiresReason: true,
    requiresCanonicalReport: true,
  },
  {
    from: "assigned",
    to: "in_progress",
    allowedRoles: ["supervisor", "sanitation_worker"],
    requiresReason: false,
  },
  {
    from: "in_progress",
    to: "cleanup_submitted",
    allowedRoles: ["supervisor", "sanitation_worker"],
    requiresReason: false,
  },
  {
    from: "cleanup_submitted",
    to: "awaiting_verification",
    allowedRoles: ["super_admin", "commissioner", "sanitation_officer", "ward_officer", "supervisor"],
    requiresReason: false,
  },
  {
    from: "awaiting_verification",
    to: "resolved",
    allowedRoles: ["super_admin", "commissioner", "sanitation_officer", "ward_officer", "supervisor"],
    requiresReason: false,
  },
  {
    from: "awaiting_verification",
    to: "rework_required",
    allowedRoles: ["super_admin", "commissioner", "sanitation_officer", "ward_officer", "supervisor"],
    requiresReason: true,
  },
  {
    from: "rework_required",
    to: "in_progress",
    allowedRoles: ["supervisor", "sanitation_worker"],
    requiresReason: false,
  },
  {
    from: "resolved",
    to: "reopened",
    allowedRoles: [
      "citizen",
      "super_admin",
      "commissioner",
      "sanitation_officer",
      "ward_officer",
      "supervisor",
    ],
    requiresReason: true,
  },
  {
    from: "reopened",
    to: "under_review",
    allowedRoles: ["super_admin", "commissioner", "sanitation_officer", "ward_officer"],
    requiresReason: false,
  },
] as const;

export function findTransitionRule(
  from: ReportStatus,
  to: ReportStatus
): TransitionRule | undefined {
  return ALLOWED_REPORT_TRANSITIONS.find((rule) => rule.from === from && rule.to === to);
}
