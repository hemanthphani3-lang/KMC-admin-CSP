import { describe, expect, it } from "vitest";
import {
  MAX_IMAGE_BYTES,
  extractAndValidateWardGeoJson,
  provisionStaffInviteSchema,
  reviewWardBoundarySchema,
  submitCandidateWardBoundarySchema,
  submitCitizenReportSchema,
  transitionComplaintSchema,
} from "../index.js";

describe("validation-schemas", () => {
  it("enforces reason and canonicalReportId on duplicate transition", () => {
    const missingCanonical = transitionComplaintSchema.safeParse({
      reportId: "11111111-1111-4111-8111-111111111111",
      fromStatus: "verified",
      toStatus: "duplicate",
      expectedVersion: 1,
      reasonText: "Duplicate report next to primary dump.",
    });
    expect(missingCanonical.success).toBe(false);

    const selfLink = transitionComplaintSchema.safeParse({
      reportId: "11111111-1111-4111-8111-111111111111",
      fromStatus: "verified",
      toStatus: "duplicate",
      expectedVersion: 1,
      reasonText: "Duplicate report next to primary dump.",
      canonicalReportId: "11111111-1111-4111-8111-111111111111",
    });
    expect(selfLink.success).toBe(false);
  });

  it("blocks invalid direct jump from submitted to resolved", () => {
    const result = transitionComplaintSchema.safeParse({
      reportId: "11111111-1111-4111-8111-111111111111",
      fromStatus: "submitted",
      toStatus: "resolved",
      expectedVersion: 1,
    });
    expect(result.success).toBe(false);
  });

  it("rejects staff invitation targeting citizen role", () => {
    const result = provisionStaffInviteSchema.safeParse({
      fullName: "Test User",
      email: "user@example.org",
      phone: "+919876543210",
      employeeId: "EMP-100",
      role: "citizen",
    });
    expect(result.success).toBe(false);
  });

  it("rejects oversized or unsupported MIME media in citizen reports", () => {
    const result = submitCitizenReportSchema.safeParse({
      idempotencyKey: "11111111-1111-4111-8111-111111111111",
      categoryId: "22222222-2222-4222-8222-222222222222",
      originalLocation: { latitude: 16.9891, longitude: 82.2475 },
      currentLocation: { latitude: 16.9891, longitude: 82.2475 },
      locationSource: "gps",
      mediaPaths: [
        {
          storagePath: "user/report/photo.gif",
          mimeType: "image/gif",
          byteSize: MAX_IMAGE_BYTES + 1,
          sha256Hash: "a".repeat(64),
        },
      ],
    });
    expect(result.success).toBe(false);
  });

  it("rejects out-of-extent or unclosed ward GeoJSON and accepts valid Kakinada Feature", () => {
    const outside = extractAndValidateWardGeoJson({
      type: "Polygon",
      coordinates: [
        [
          [78.4, 17.3],
          [78.5, 17.3],
          [78.5, 17.4],
          [78.4, 17.4],
          [78.4, 17.3],
        ],
      ],
    });
    expect(outside.ok).toBe(false);
    expect(outside.errors.some((e) => e.includes("Kakinada"))).toBe(true);

    const unclosed = extractAndValidateWardGeoJson({
      type: "Polygon",
      coordinates: [
        [
          [82.23, 16.95],
          [82.24, 16.95],
          [82.24, 16.96],
          [82.23, 16.96],
        ],
      ],
    });
    expect(unclosed.ok).toBe(false);

    const valid = extractAndValidateWardGeoJson({
      type: "Feature",
      geometry: {
        type: "Polygon",
        coordinates: [
          [
            [82.23, 16.95],
            [82.24, 16.95],
            [82.24, 16.96],
            [82.23, 16.96],
            [82.23, 16.95],
          ],
        ],
      },
      properties: { ward_number: 1 },
    });
    expect(valid.ok).toBe(true);
    expect(valid.geometry?.type).toBe("Polygon");

    const candidateCheck = submitCandidateWardBoundarySchema.safeParse({
      wardId: "11111111-1111-4111-8111-111111111111",
      geojson: valid.geometry,
      sourceType: "manual_digitization",
      sourceDocument: "AP Gazette 21 Oct 2026 Draft Trace",
      digitizationMethod: "qgis_manual",
      confidenceLevel: "low",
      submitForReview: true,
    });
    expect(candidateCheck.success).toBe(true);
  });

  it("enforces mandatory notes when rejecting a boundary version", () => {
    const missingNotes = reviewWardBoundarySchema.safeParse({
      versionId: "11111111-1111-4111-8111-111111111111",
      action: "rejected",
      notes: "no",
    });
    expect(missingNotes.success).toBe(false);

    const validReject = reviewWardBoundarySchema.safeParse({
      versionId: "11111111-1111-4111-8111-111111111111",
      action: "rejected",
      notes: "East canal alignment does not match AP Gazette schedule.",
    });
    expect(validReject.success).toBe(true);
  });
});
