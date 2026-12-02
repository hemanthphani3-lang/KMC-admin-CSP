import { z } from "https://esm.sh/zod@3.25.0";
import {
  errorResponse,
  getRequestId,
  handlePreflight,
  jsonResponse,
  logStructured,
} from "../_shared/http.ts";
import { requireAuthenticatedContext } from "../_shared/auth.ts";
import {
  ALLOWED_IMAGE_MIME_TYPES,
  MAX_IMAGE_BYTES,
  geoPointSchema,
  hasAllowedMagicBytes,
  parseJsonBody,
  uuidSchema,
} from "../_shared/validation.ts";

const syncOpSchema = z.object({
  clientOperationId: uuidSchema,
  deviceInstallationId: z.string().trim().min(4).max(128),
  operationType: z.enum([
    "start_assignment",
    "upload_evidence_meta",
    "submit_checklist",
    "submit_cleanup",
  ]),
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
        evidencePhase: z.enum(["before", "during", "after", "rework_after"]),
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

Deno.serve(async (req) => {
  const preflight = handlePreflight(req);
  if (preflight) return preflight;

  const requestId = getRequestId(req);
  const auth = await requireAuthenticatedContext(req, ["sanitation_worker", "supervisor"]);
  if (!auth.ok) {
    return errorResponse(auth.code, auth.message, requestId);
  }

  const parsed = await parseJsonBody(req, syncOpSchema);
  if (!parsed.ok) {
    return errorResponse("VALIDATION_ERROR", parsed.message, requestId, { issues: parsed.issues });
  }

  if (parsed.data.operationType === "upload_evidence_meta" && parsed.data.evidenceItems) {
    for (const item of parsed.data.evidenceItems) {
      if (!item.storagePath.startsWith(`${auth.ctx.userId}/`)) {
        return errorResponse("FORBIDDEN_ROLE", "Invalid evidence storage path.", requestId);
      }
      const { data: blob, error: dlErr } = await auth.ctx.adminClient.storage
        .from("task-evidence-private")
        .download(item.storagePath);
      if (dlErr || !blob) {
        return errorResponse("VALIDATION_ERROR", `Missing uploaded evidence: ${item.storagePath}`, requestId);
      }
      if (blob.size <= 0 || blob.size > MAX_IMAGE_BYTES) {
        return errorResponse("VALIDATION_ERROR", "Evidence exceeds 5MB limit.", requestId);
      }
      const header = new Uint8Array(await blob.slice(0, 16).arrayBuffer());
      if (!hasAllowedMagicBytes(header, item.mimeType)) {
        return errorResponse("VALIDATION_ERROR", "Evidence signature mismatch.", requestId);
      }
    }
  }

  const { data, error } = await auth.ctx.userClient.rpc("sync_staff_operation_tx", {
    p_client_operation_id: parsed.data.clientOperationId,
    p_device_installation_id: parsed.data.deviceInstallationId,
    p_operation_type: parsed.data.operationType,
    p_assignment_id: parsed.data.assignmentId,
    p_report_id: parsed.data.reportId,
    p_expected_assignment_version: parsed.data.expectedAssignmentVersion,
    p_client_timestamp: parsed.data.clientTimestamp,
    p_notes: parsed.data.notes ?? null,
    p_checklist_updates: parsed.data.checklistUpdates ?? [],
    p_evidence_items: parsed.data.evidenceItems ?? [],
  });

  if (error || !data || data.length === 0) {
    logStructured("warn", { request_id: requestId, fn: "sync-staff-operation", error: error?.message });
    return errorResponse("VALIDATION_ERROR", error?.message ?? "Sync failed.", requestId);
  }

  const result = data[0];
  if (result.sync_status === "rejected_stale_assignment") {
    return errorResponse("STALE_ASSIGNMENT", result.server_message, requestId, result);
  }
  if (result.sync_status === "rejected_conflict") {
    return errorResponse("VERSION_CONFLICT", result.server_message, requestId, result);
  }

  return jsonResponse(result, 200, requestId);
});
