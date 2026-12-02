import { describe, expect, it } from "vitest";
import {
  ALLOWED_REPORT_TRANSITIONS,
  BOUNDARY_VERIFICATION_STATUSES,
  REPORT_STATUSES,
  findTransitionRule,
  isAdminPortalRole,
  isCitywideOpsRole,
  isOfficialBoundaryConfirmed,
} from "../index.js";

describe("shared-types roles and transitions", () => {
  it("keeps sanitation_worker and citizen out of admin portal", () => {
    expect(isAdminPortalRole("sanitation_worker")).toBe(false);
    expect(isAdminPortalRole("citizen")).toBe(false);
    expect(isAdminPortalRole("ward_officer")).toBe(true);
    expect(isCitywideOpsRole("ward_officer")).toBe(false);
    expect(isCitywideOpsRole("commissioner")).toBe(true);
  });

  it("ensures every report status participates in valid transitions", () => {
    for (const status of REPORT_STATUSES) {
      const hasOutbound = ALLOWED_REPORT_TRANSITIONS.some((t) => t.from === status);
      const hasInbound = ALLOWED_REPORT_TRANSITIONS.some((t) => t.to === status);
      expect(hasOutbound || hasInbound).toBe(true);
    }
  });

  it("denies sanitation_worker from resolving awaiting_verification", () => {
    const rule = findTransitionRule("awaiting_verification", "resolved");
    expect(rule).toBeDefined();
    expect(rule?.allowedRoles).not.toContain("sanitation_worker");
    expect(rule?.allowedRoles).not.toContain("citizen");
  });

  it("exposes all 8 verification states and strictly gates official confirmation", () => {
    expect(BOUNDARY_VERIFICATION_STATUSES).toHaveLength(8);
    expect(
      isOfficialBoundaryConfirmed("draft", "unconfirmed", false)
    ).toBe(false);
    expect(
      isOfficialBoundaryConfirmed(
        "verified_against_source",
        "pending_verification",
        false
      )
    ).toBe(false);
    expect(
      isOfficialBoundaryConfirmed(
        "municipally_approved",
        "verified_official",
        true
      )
    ).toBe(true);
  });
});
