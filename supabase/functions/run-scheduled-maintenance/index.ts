import {
  errorResponse,
  getRequestId,
  handlePreflight,
  jsonResponse,
  logStructured,
} from "../_shared/http.ts";
import { createAdminClient, requireCronSecret } from "../_shared/auth.ts";

Deno.serve(async (req) => {
  const preflight = handlePreflight(req);
  if (preflight) return preflight;

  const requestId = getRequestId(req);
  if (!requireCronSecret(req)) {
    return errorResponse("UNAUTHENTICATED", "Valid cron secret required.", requestId);
  }

  const now = new Date();
  const bucketMinutes = Math.floor(now.getUTCMinutes() / 15) * 15;
  const runKey = `maint:${now.getUTCFullYear()}-${String(now.getUTCMonth() + 1).padStart(2, "0")}-${String(now.getUTCDate()).padStart(2, "0")}T${String(now.getUTCHours()).padStart(2, "0")}:${String(bucketMinutes).padStart(2, "0")}`;
  const escRunKey = `esc:${runKey}`;

  const admin = createAdminClient();
  const [{ data: maintData, error: maintErr }, { data: escData, error: escErr }] =
    await Promise.all([
      admin.rpc("run_maintenance_cycle", { p_run_key: runKey }),
      admin.rpc("run_sla_escalation_and_analytics_cycle", { p_run_key: escRunKey }),
    ]);

  if (maintErr || escErr) {
    const errMsg = maintErr?.message ?? escErr?.message ?? "Scheduled maintenance failed";
    logStructured("error", { request_id: requestId, fn: "run-scheduled-maintenance", error: errMsg });
    return errorResponse("INTERNAL_ERROR", errMsg, requestId);
  }

  logStructured("info", {
    request_id: requestId,
    fn: "run-scheduled-maintenance",
    run_key: runKey,
    maintenance: maintData?.[0],
    escalations: escData?.[0],
  });

  return jsonResponse(
    {
      run_key: runKey,
      maintenance: maintData?.[0] ?? null,
      escalations: escData?.[0] ?? null,
    },
    200,
    requestId
  );
});
