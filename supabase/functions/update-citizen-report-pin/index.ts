import { z } from "https://esm.sh/zod@3.25.0";
import {
  errorResponse,
  getRequestId,
  handlePreflight,
  jsonResponse,
} from "../_shared/http.ts";
import { requireAuthenticatedContext } from "../_shared/auth.ts";
import { geoPointSchema, parseJsonBody, uuidSchema } from "../_shared/validation.ts";

const updatePinSchema = z.object({
  reportId: uuidSchema,
  expectedVersion: z.number().int().positive(),
  newLocation: geoPointSchema,
  locationAccuracyM: z.number().min(0).max(50000).optional(),
  locationSource: z.enum(["gps", "network", "manual_pin", "admin_corrected"]),
  changeReason: z.string().trim().min(3).max(300),
});

Deno.serve(async (req) => {
  const preflight = handlePreflight(req);
  if (preflight) return preflight;

  const requestId = getRequestId(req);
  const auth = await requireAuthenticatedContext(req, ["citizen"]);
  if (!auth.ok) {
    return errorResponse(auth.code, auth.message, requestId);
  }

  const parsed = await parseJsonBody(req, updatePinSchema);
  if (!parsed.ok) {
    return errorResponse("VALIDATION_ERROR", parsed.message, requestId, { issues: parsed.issues });
  }

  const { data, error } = await auth.ctx.userClient.rpc("update_citizen_report_location", {
    p_report_id: parsed.data.reportId,
    p_expected_version: parsed.data.expectedVersion,
    p_lat: parsed.data.newLocation.latitude,
    p_lng: parsed.data.newLocation.longitude,
    p_accuracy_m: parsed.data.locationAccuracyM ?? null,
    p_location_source: parsed.data.locationSource,
    p_change_reason: parsed.data.changeReason,
  });

  if (error || !data || data.length === 0) {
    const msg = error?.message ?? "Location update failed";
    if (msg.includes("VERSION_CONFLICT")) return errorResponse("VERSION_CONFLICT", msg, requestId);
    if (msg.includes("Forbidden")) return errorResponse("FORBIDDEN_ROLE", msg, requestId);
    return errorResponse("VALIDATION_ERROR", msg, requestId);
  }

  return jsonResponse(data[0], 200, requestId);
});
