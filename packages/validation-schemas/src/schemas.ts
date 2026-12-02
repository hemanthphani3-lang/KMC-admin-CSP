import { z } from "zod";
import {
  APP_ROLES,
  EVIDENCE_PHASES,
  LOCALES,
  LOCATION_SOURCES,
  NOTIFICATION_CHANNELS,
  REPORT_PRIORITIES,
  REPORT_STATUSES,
  SYNC_OPERATION_TYPES,
  findTransitionRule,
} from "@kmc/shared-types";

export const MAX_IMAGE_BYTES = 5 * 1024 * 1024;
export const ALLOWED_IMAGE_MIME_TYPES = [
  "image/jpeg",
  "image/png",
  "image/webp",
] as const;
export const DEFAULT_REOPEN_WINDOW_DAYS = 7;

export const uuidSchema = z.string().uuid();

export const geoPointSchema = z.object({
  latitude: z.number().min(-90).max(90),
  longitude: z.number().min(-180).max(180),
});

export const uploadUrlRequestSchema = z.object({
  targetKind: z.enum(["report_media", "task_evidence"]),
  entityId: uuidSchema,
  mimeType: z.enum(ALLOWED_IMAGE_MIME_TYPES),
  byteSize: z.number().int().positive().max(MAX_IMAGE_BYTES),
  sha256Hash: z.string().regex(/^[a-fA-F0-9]{64}$/),
});

export const submitCitizenReportSchema = z.object({
  idempotencyKey: uuidSchema,
  categoryId: uuidSchema,
  description: z.string().trim().max(2000).optional(),
  landmarkText: z.string().trim().max(250).optional(),
  originalLocation: geoPointSchema,
  currentLocation: geoPointSchema,
  locationAccuracyM: z.number().min(0).max(50000).optional(),
  locationSource: z.enum(LOCATION_SOURCES),
  mediaPaths: z
    .array(
      z.object({
        storagePath: z.string().min(5).max(500),
        mimeType: z.enum(ALLOWED_IMAGE_MIME_TYPES),
        byteSize: z.number().int().positive().max(MAX_IMAGE_BYTES),
        sha256Hash: z.string().regex(/^[a-fA-F0-9]{64}$/),
        widthPx: z.number().int().positive().max(12000).optional(),
        heightPx: z.number().int().positive().max(12000).optional(),
      })
    )
    .max(5),
});

export const updateReportPinSchema = z.object({
  reportId: uuidSchema,
  expectedVersion: z.number().int().positive(),
  newLocation: geoPointSchema,
  locationAccuracyM: z.number().min(0).max(50000).optional(),
  locationSource: z.enum(LOCATION_SOURCES),
  changeReason: z.string().trim().min(3).max(300),
});

export const transitionComplaintSchema = z
  .object({
    reportId: uuidSchema,
    fromStatus: z.enum(REPORT_STATUSES),
    toStatus: z.enum(REPORT_STATUSES),
    expectedVersion: z.number().int().positive(),
    reasonCode: z.string().trim().min(2).max(64).optional(),
    reasonText: z.string().trim().min(10).max(1000).optional(),
    canonicalReportId: uuidSchema.optional(),
    priority: z.enum(REPORT_PRIORITIES).optional(),
  })
  .superRefine((val, ctx) => {
    const rule = findTransitionRule(val.fromStatus, val.toStatus);
    if (!rule) {
      ctx.addIssue({
        code: z.ZodIssueCode.custom,
        message: `Transition from ${val.fromStatus} to ${val.toStatus} is not permitted.`,
        path: ["toStatus"],
      });
      return;
    }
    if (rule.requiresReason && !val.reasonText) {
      ctx.addIssue({
        code: z.ZodIssueCode.custom,
        message: `A reason (minimum 10 characters) is required for transition to ${val.toStatus}.`,
        path: ["reasonText"],
      });
    }
    if (rule.requiresCanonicalReport && !val.canonicalReportId) {
      ctx.addIssue({
        code: z.ZodIssueCode.custom,
        message: "Canonical report ID is required when marking a report as duplicate.",
        path: ["canonicalReportId"],
      });
    }
    if (val.canonicalReportId && val.canonicalReportId === val.reportId) {
      ctx.addIssue({
        code: z.ZodIssueCode.custom,
        message: "A report cannot be marked as a duplicate of itself.",
        path: ["canonicalReportId"],
      });
    }
  });

export const assignComplaintItemSchema = z
  .object({
    reportId: uuidSchema,
    expectedReportVersion: z.number().int().positive(),
    teamId: uuidSchema.optional(),
    assignedWorkerId: uuidSchema.optional(),
    supervisorId: uuidSchema.optional(),
    priority: z.enum(REPORT_PRIORITIES).optional(),
    instructions: z.string().trim().max(1000).optional(),
    dueAt: z.string().datetime().optional(),
  })
  .refine((val) => Boolean(val.teamId || val.assignedWorkerId), {
    message: "Either teamId or assignedWorkerId must be supplied.",
  });

export const provisionStaffInviteSchema = z.object({
  fullName: z.string().trim().min(2).max(150),
  email: z.string().trim().email().max(255),
  phone: z.string().trim().min(8).max(20),
  employeeId: z.string().trim().min(2).max(64),
  role: z.enum(APP_ROLES).refine((r) => r !== "citizen", {
    message: "Staff invitations cannot grant the citizen role.",
  }),
  assignedWardId: uuidSchema.optional(),
  assignedTeamId: uuidSchema.optional(),
  expiresInHours: z.number().int().min(1).max(168).default(72),
});

export const acceptStaffInviteSchema = z.object({
  inviteToken: z.string().trim().min(24).max(256),
  preferredLocale: z.enum(LOCALES).default("en"),
});

export const syncStaffOperationSchema = z.object({
  clientOperationId: uuidSchema,
  deviceInstallationId: z.string().trim().min(4).max(128),
  operationType: z.enum(SYNC_OPERATION_TYPES),
  assignmentId: uuidSchema,
  reportId: uuidSchema,
  expectedAssignmentVersion: z.number().int().positive(),
  clientTimestamp: z.string().datetime(),
  notes: z.string().trim().max(1000).optional(),
  checklistUpdates: z
    .array(
      z.object({
        checklistId: uuidSchema,
        isCompleted: z.boolean(),
        notes: z.string().trim().max(500).optional(),
      })
    )
    .optional(),
  evidenceItems: z
    .array(
      z.object({
        evidencePhase: z.enum(EVIDENCE_PHASES),
        storagePath: z.string().min(5).max(500),
        mimeType: z.enum(ALLOWED_IMAGE_MIME_TYPES),
        byteSize: z.number().int().positive().max(MAX_IMAGE_BYTES),
        sha256Hash: z.string().regex(/^[a-fA-F0-9]{64}$/),
        capturedLocation: geoPointSchema.optional(),
        capturedAccuracyM: z.number().min(0).max(50000).optional(),
        deviceCapturedAt: z.string().datetime(),
      })
    )
    .optional(),
});

export const registerNotificationDeviceSchema = z.object({
  appKind: z.enum(["citizen_app", "staff_app", "admin_web"]),
  platform: z.enum(["android", "ios", "web"]),
  transport: z.enum(NOTIFICATION_CHANNELS).refine(
    (ch) => ch !== "email",
    "Device registration only applies to push or in-app transports."
  ),
  endpointOrToken: z.string().trim().min(8).max(2048),
  deviceInstallationId: z.string().trim().min(4).max(128),
  vapidP256dh: z.string().max(256).optional(),
  vapidAuth: z.string().max(256).optional(),
});

export const dataSubjectRequestSchema = z.object({
  requestType: z.enum(["account_deletion", "data_export", "rectification"]),
  reason: z.string().trim().min(5).max(1000),
});
