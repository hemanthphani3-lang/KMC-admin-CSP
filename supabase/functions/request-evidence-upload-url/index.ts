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
  parseJsonBody,
  uuidSchema,
} from "../_shared/validation.ts";

const evidenceUrlSchema = z.object({
  assignmentId: uuidSchema,
  evidencePhase: z.enum(["before", "during", "after", "rework_after"]),
  mimeType: z.enum(ALLOWED_IMAGE_MIME_TYPES),
  byteSize: z.number().int().positive().max(MAX_IMAGE_BYTES),
  sha256Hash: z.string().regex(/^[a-fA-F0-9]{64}$/),
});

const EXT_BY_MIME: Record<string, string> = {
  "image/jpeg": "jpg",
  "image/png": "png",
  "image/webp": "webp",
};

Deno.serve(async (req) => {
  const preflight = handlePreflight(req);
  if (preflight) return preflight;

  const requestId = getRequestId(req);
  const auth = await requireAuthenticatedContext(req, ["sanitation_worker", "supervisor"]);
  if (!auth.ok) {
    return errorResponse(auth.code, auth.message, requestId);
  }

  const parsed = await parseJsonBody(req, evidenceUrlSchema);
  if (!parsed.ok) {
    return errorResponse("VALIDATION_ERROR", parsed.message, requestId, { issues: parsed.issues });
  }

  // Verify assignment is still active and authorized for caller before issuing upload URL
  const { data: assignment, error: aErr } = await auth.ctx.userClient
    .from("assignments")
    .select("id, is_current, status, assigned_worker_id, supervisor_id")
    .eq("id", parsed.data.assignmentId)
    .single();

  if (aErr || !assignment || !assignment.is_current || assignment.status === "revoked") {
    return errorResponse("STALE_ASSIGNMENT", "Assignment is no longer current or has been revoked.", requestId);
  }

  const ext = EXT_BY_MIME[parsed.data.mimeType] ?? "bin";
  const storagePath = `${auth.ctx.userId}/${parsed.data.assignmentId}/${parsed.data.evidencePhase}_${crypto.randomUUID()}.${ext}`;

  const { data, error } = await auth.ctx.adminClient.storage
    .from("task-evidence-private")
    .createSignedUploadUrl(storagePath);

  if (error || !data) {
    logStructured("error", { request_id: requestId, fn: "request-evidence-upload-url", error: error?.message });
    return errorResponse("STORAGE_UNAVAILABLE", "Unable to issue signed evidence upload URL.", requestId);
  }

  return jsonResponse(
    {
      bucket: "task-evidence-private",
      storage_path: storagePath,
      signed_url: data.signedUrl,
      token: data.token,
      max_bytes: MAX_IMAGE_BYTES,
    },
    200,
    requestId
  );
});
