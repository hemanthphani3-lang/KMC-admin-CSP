import { z } from "https://esm.sh/zod@3.25.0";
import {
  errorResponse,
  getRequestId,
  handlePreflight,
  jsonResponse,
} from "../_shared/http.ts";
import { requireAuthenticatedContext } from "../_shared/auth.ts";
import { parseJsonBody, uuidSchema } from "../_shared/validation.ts";

const assignItemSchema = z
  .object({
    reportId: uuidSchema,
    expectedReportVersion: z.number().int().positive(),
    teamId: uuidSchema.optional(),
    assignedWorkerId: uuidSchema.optional(),
    supervisorId: uuidSchema.optional(),
    priority: z.enum(["low", "medium", "high", "critical"]).optional(),
    instructions: z.string().trim().max(1000).optional(),
    dueAt: z.string().datetime().optional(),
  })
  .refine((v) => Boolean(v.teamId || v.assignedWorkerId), {
    message: "Either teamId or assignedWorkerId is required.",
  });

const batchAssignSchema = z.object({
  items: z.array(assignItemSchema).min(1).max(50),
});

Deno.serve(async (req) => {
  const preflight = handlePreflight(req);
  if (preflight) return preflight;

  const requestId = getRequestId(req);
  const auth = await requireAuthenticatedContext(req, [
    "super_admin",
    "commissioner",
    "sanitation_officer",
    "ward_officer",
    "supervisor",
  ]);
  if (!auth.ok) {
    return errorResponse(auth.code, auth.message, requestId);
  }

  const parsed = await parseJsonBody(req, batchAssignSchema);
  if (!parsed.ok) {
    return errorResponse("VALIDATION_ERROR", parsed.message, requestId, { issues: parsed.issues });
  }

  const results: Array<{
    reportId: string;
    ok: boolean;
    assignmentId?: string;
    newReportVersion?: number;
    errorCode?: string;
    message?: string;
  }> = [];

  for (const item of parsed.data.items) {
    const { data, error } = await auth.ctx.userClient.rpc("assign_waste_report", {
      p_report_id: item.reportId,
      p_expected_report_version: item.expectedReportVersion,
      p_team_id: item.teamId ?? null,
      p_assigned_worker_id: item.assignedWorkerId ?? null,
      p_supervisor_id: item.supervisorId ?? null,
      p_priority: item.priority ?? null,
      p_instructions: item.instructions ?? null,
      p_due_at: item.dueAt ?? null,
    });

    if (error || !data || data.length === 0) {
      const msg = error?.message ?? "Assignment failed";
      results.push({
        reportId: item.reportId,
        ok: false,
        errorCode: msg.includes("VERSION_CONFLICT")
          ? "VERSION_CONFLICT"
          : msg.includes("Forbidden")
          ? "FORBIDDEN_WARD_SCOPE"
          : "VALIDATION_ERROR",
        message: msg,
      });
    } else {
      results.push({
        reportId: item.reportId,
        ok: true,
        assignmentId: data[0].assignment_id,
        newReportVersion: data[0].new_report_version,
      });
    }
  }

  const succeeded = results.filter((r) => r.ok).length;
  const failed = results.length - succeeded;
  const httpStatus = failed > 0 && succeeded === 0 ? 409 : failed > 0 ? 207 : 200;

  return jsonResponse({ total: results.length, succeeded, failed, results }, httpStatus, requestId);
});
