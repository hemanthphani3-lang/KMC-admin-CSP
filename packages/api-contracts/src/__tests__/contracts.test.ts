import { describe, expect, it } from "vitest";
import { ALLOWED_REPORT_TRANSITIONS, APP_ROLES, REPORT_STATUSES } from "@kmc/shared-types";
import { API_ERROR_CODES, EDGE_FUNCTIONS, httpStatusForErrorCode } from "../index.js";

describe("api-contracts consistency", () => {
  it("covers all 7 roles and 12 report statuses", () => {
    expect(APP_ROLES).toHaveLength(7);
    expect(REPORT_STATUSES).toHaveLength(12);
    expect(ALLOWED_REPORT_TRANSITIONS.length).toBeGreaterThanOrEqual(13);
  });

  it("maps critical conflict error codes to HTTP 409", () => {
    expect(httpStatusForErrorCode("VERSION_CONFLICT")).toBe(409);
    expect(httpStatusForErrorCode("STALE_ASSIGNMENT")).toBe(409);
    expect(httpStatusForErrorCode("INVALID_TRANSITION")).toBe(409);
    expect(API_ERROR_CODES.UNAUTHENTICATED).toBe(401);
  });

  it("never grants citizen access to admin export or staff invite endpoints", () => {
    expect(EDGE_FUNCTIONS.EXPORT_OPERATIONAL_REPORT.allowedRoles).not.toContain("citizen");
    expect(EDGE_FUNCTIONS.PROVISION_STAFF_INVITE.allowedRoles).not.toContain("citizen");
    expect(EDGE_FUNCTIONS.TRANSITION_COMPLAINT.allowedRoles).not.toContain("sanitation_worker");
  });
});
