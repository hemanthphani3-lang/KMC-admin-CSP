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

const uploadUrlSchema = z.object({
  draftReportId: uuidSchema,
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
  const auth = await requireAuthenticatedContext(req, ["citizen"]);
  if (!auth.ok) {
    return errorResponse(auth.code, auth.message, requestId);
  }

  const parsed = await parseJsonBody(req, uploadUrlSchema);
  if (!parsed.ok) {
    return errorResponse("VALIDATION_ERROR", parsed.message, requestId, { issues: parsed.issues });
  }

  const ext = EXT_BY_MIME[parsed.data.mimeType] ?? "bin";
  const storagePath = `${auth.ctx.userId}/${parsed.data.draftReportId}/${crypto.randomUUID()}.${ext}`;

  const { data, error } = await auth.ctx.adminClient.storage
    .from("report-media-private")
    .createSignedUploadUrl(storagePath);

  if (error || !data) {
    logStructured("error", { request_id: requestId, fn: "request-report-upload-url", error: error?.message });
    return errorResponse("STORAGE_UNAVAILABLE", "Unable to issue signed upload URL.", requestId);
  }

  return jsonResponse(
    {
      bucket: "report-media-private",
      storage_path: storagePath,
      signed_url: data.signedUrl,
      token: data.token,
      max_bytes: MAX_IMAGE_BYTES,
    },
    200,
    requestId
  );
});
