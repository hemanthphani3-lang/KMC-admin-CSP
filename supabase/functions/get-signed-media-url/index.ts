import { z } from "https://esm.sh/zod@3.25.0";
import {
  errorResponse,
  getRequestId,
  handlePreflight,
  jsonResponse,
} from "../_shared/http.ts";
import { requireAuthenticatedContext } from "../_shared/auth.ts";
import { parseJsonBody } from "../_shared/validation.ts";

const signedMediaSchema = z.object({
  bucket: z.enum(["report-media-private", "task-evidence-private"]),
  storagePath: z.string().trim().min(5).max(500),
});

Deno.serve(async (req) => {
  const preflight = handlePreflight(req);
  if (preflight) return preflight;

  const requestId = getRequestId(req);
  const auth = await requireAuthenticatedContext(req);
  if (!auth.ok) {
    return errorResponse(auth.code, auth.message, requestId);
  }

  const parsed = await parseJsonBody(req, signedMediaSchema);
  if (!parsed.ok) {
    return errorResponse("VALIDATION_ERROR", parsed.message, requestId, { issues: parsed.issues });
  }

  // Rely on userClient RLS query on metadata tables to confirm caller has authorization to inspect this path
  if (parsed.data.bucket === "report-media-private") {
    const { data: row } = await auth.ctx.userClient
      .from("report_media")
      .select("id, report_id")
      .eq("storage_path", parsed.data.storagePath)
      .maybeSingle();

    if (!row) {
      return errorResponse("FORBIDDEN_ROLE", "Access to requested report media is denied.", requestId);
    }
  } else {
    const { data: row } = await auth.ctx.userClient
      .from("task_evidence")
      .select("id, report_id")
      .eq("storage_path", parsed.data.storagePath)
      .maybeSingle();

    if (!row) {
      return errorResponse("FORBIDDEN_ROLE", "Access to requested task evidence is denied.", requestId);
    }
  }

  const { data: signed, error } = await auth.ctx.adminClient.storage
    .from(parsed.data.bucket)
    .createSignedUrl(parsed.data.storagePath, 120);

  if (error || !signed) {
    return errorResponse("STORAGE_UNAVAILABLE", "Unable to generate signed media URL.", requestId);
  }

  await auth.ctx.adminClient.from("data_access_logs").insert({
    request_id: requestId,
    actor_id: auth.ctx.userId,
    actor_role: auth.ctx.roles[0]?.role ?? "citizen",
    access_kind: "signed_media_url",
    resource_scope: `${parsed.data.bucket}/${parsed.data.storagePath}`,
    record_count: 1,
  });

  return jsonResponse({ signed_url: signed.signedUrl, expires_in_seconds: 120 }, 200, requestId);
});
