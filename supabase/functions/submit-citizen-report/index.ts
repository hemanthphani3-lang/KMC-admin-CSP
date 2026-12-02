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

const submitReportSchema = z.object({
  idempotencyKey: uuidSchema,
  categoryId: uuidSchema,
  description: z.string().trim().max(2000).optional(),
  landmarkText: z.string().trim().max(250).optional(),
  originalLocation: geoPointSchema,
  currentLocation: geoPointSchema,
  locationAccuracyM: z.number().min(0).max(50000).optional(),
  locationSource: z.enum(["gps", "network", "manual_pin", "admin_corrected"]),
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
    .max(5)
    .default([]),
});

Deno.serve(async (req) => {
  const preflight = handlePreflight(req);
  if (preflight) return preflight;

  const requestId = getRequestId(req);
  const auth = await requireAuthenticatedContext(req, ["citizen"]);
  if (!auth.ok) {
    return errorResponse(auth.code, auth.message, requestId);
  }

  const parsed = await parseJsonBody(req, submitReportSchema);
  if (!parsed.ok) {
    return errorResponse("VALIDATION_ERROR", parsed.message, requestId, { issues: parsed.issues });
  }

  // Verify each referenced Storage object exists, belongs to caller, and matches magic bytes + size bounds
  for (const media of parsed.data.mediaPaths) {
    if (!media.storagePath.startsWith(`${auth.ctx.userId}/`)) {
      return errorResponse("FORBIDDEN_ROLE", "Invalid storage path ownership.", requestId);
    }
    const { data: blob, error: dlErr } = await auth.ctx.adminClient.storage
      .from("report-media-private")
      .download(media.storagePath);

    if (dlErr || !blob) {
      return errorResponse("VALIDATION_ERROR", `Uploaded media object not found: ${media.storagePath}`, requestId);
    }
    if (blob.size <= 0 || blob.size > MAX_IMAGE_BYTES) {
      return errorResponse("VALIDATION_ERROR", "Uploaded file exceeds 5MB limit.", requestId);
    }
    const headerSlice = new Uint8Array(await blob.slice(0, 16).arrayBuffer());
    if (!hasAllowedMagicBytes(headerSlice, media.mimeType)) {
      return errorResponse("VALIDATION_ERROR", "Uploaded file signature does not match declared MIME type.", requestId);
    }
  }

  const { data, error } = await auth.ctx.userClient.rpc("create_citizen_report", {
    p_idempotency_key: parsed.data.idempotencyKey,
    p_category_id: parsed.data.categoryId,
    p_description: parsed.data.description ?? null,
    p_landmark_text: parsed.data.landmarkText ?? null,
    p_orig_lat: parsed.data.originalLocation.latitude,
    p_orig_lng: parsed.data.originalLocation.longitude,
    p_curr_lat: parsed.data.currentLocation.latitude,
    p_curr_lng: parsed.data.currentLocation.longitude,
    p_location_accuracy_m: parsed.data.locationAccuracyM ?? null,
    p_location_source: parsed.data.locationSource,
    p_media: parsed.data.mediaPaths,
  });

  if (error || !data || data.length === 0) {
    logStructured("error", { request_id: requestId, fn: "submit-citizen-report", error: error?.message });
    return errorResponse("INTERNAL_ERROR", error?.message ?? "Failed to create waste report.", requestId);
  }

  const created = data[0];
  logStructured("info", {
    request_id: requestId,
    fn: "submit-citizen-report",
    report_id: created.report_id,
    replay: created.is_idempotent_replay,
  });
  return jsonResponse(created, created.is_idempotent_replay ? 200 : 201, requestId);
});
