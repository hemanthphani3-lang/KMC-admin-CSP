import { z } from "zod";
import {
  BOUNDARY_CONFIDENCE_LEVELS,
  BOUNDARY_VERIFICATION_STATUSES,
  GEOGRAPHY_APPROVAL_ACTIONS,
  GEOGRAPHY_SOURCE_TYPES,
} from "@kmc/shared-types";
import { uuidSchema } from "./schemas.js";

/**
 * Plausible WGS84 bounding box for Kakinada Municipal Corporation jurisdiction
 * matching PostGIS checks in `submit_candidate_ward_boundary`.
 */
export const KAKINADA_WGS84_BOUNDS = {
  minLng: 82.1,
  maxLng: 82.4,
  minLat: 16.85,
  maxLat: 17.12,
} as const;

export const GEOJSON_POLYGON_TYPES = ["Polygon", "MultiPolygon"] as const;

const coordinatePairSchema = z.tuple([
  z.number().finite().min(-180).max(180),
  z.number().finite().min(-90).max(90),
]);

const linearRingSchema = z
  .array(coordinatePairSchema)
  .min(4, "A linear ring requires at least 4 coordinates (closed loop).")
  .refine((ring) => {
    const first = ring[0];
    const last = ring[ring.length - 1];
    return (
      first !== undefined &&
      last !== undefined &&
      first[0] === last[0] &&
      first[1] === last[1]
    );
  }, "Polygon ring must be closed (first and last coordinate must match).");

export const polygonGeometrySchema = z.object({
  type: z.literal("Polygon"),
  coordinates: z
    .array(linearRingSchema)
    .min(1, "Polygon must have at least one outer ring."),
});

export const multiPolygonGeometrySchema = z.object({
  type: z.literal("MultiPolygon"),
  coordinates: z
    .array(z.array(linearRingSchema).min(1))
    .min(1, "MultiPolygon must contain at least one Polygon."),
});

export const wardBoundaryGeoJsonGeometrySchema = z.discriminatedUnion("type", [
  polygonGeometrySchema,
  multiPolygonGeometrySchema,
]);

export type WardBoundaryGeoJsonGeometry = z.infer<
  typeof wardBoundaryGeoJsonGeometrySchema
>;

export interface GeoJsonPreFlightResult {
  ok: boolean;
  geometry: WardBoundaryGeoJsonGeometry | null;
  errors: string[];
  warnings: string[];
  bbox: [number, number, number, number] | null;
  vertexCount: number;
}

/**
 * Extract a Polygon or MultiPolygon from a raw GeoJSON Geometry, Feature,
 * or single-feature FeatureCollection and verify WGS84 + Kakinada plausibility bounds.
 */
export function extractAndValidateWardGeoJson(
  input: unknown
): GeoJsonPreFlightResult {
  if (!input || typeof input !== "object") {
    return {
      ok: false,
      geometry: null,
      errors: ["GeoJSON input must be a JSON object."],
      warnings: [],
      bbox: null,
      vertexCount: 0,
    };
  }

  const record = input as Record<string, unknown>;
  let candidateGeometry: unknown = input;

  if (record.type === "Feature") {
    candidateGeometry = record.geometry;
  } else if (record.type === "FeatureCollection") {
    const features = Array.isArray(record.features) ? record.features : [];
    if (features.length !== 1) {
      return {
        ok: false,
        geometry: null,
        errors: [
          `Single-ward GeoJSON upload expects exactly 1 Feature in FeatureCollection (got ${features.length}).`,
        ],
        warnings: [],
        bbox: null,
        vertexCount: 0,
      };
    }
    const first = features[0] as Record<string, unknown> | undefined;
    candidateGeometry = first?.geometry;
  }

  const parsed = wardBoundaryGeoJsonGeometrySchema.safeParse(candidateGeometry);
  if (!parsed.success) {
    return {
      ok: false,
      geometry: null,
      errors: parsed.error.issues.map(
        (i) => `${i.path.join(".") || "geometry"}: ${i.message}`
      ),
      warnings: [],
      bbox: null,
      vertexCount: 0,
    };
  }

  const geometry = parsed.data;
  const rings: [number, number][][] =
    geometry.type === "Polygon"
      ? geometry.coordinates
      : geometry.coordinates.flat();

  let minLng = Infinity;
  let minLat = Infinity;
  let maxLng = -Infinity;
  let maxLat = -Infinity;
  let vertexCount = 0;

  for (const ring of rings) {
    for (const [lng, lat] of ring) {
      vertexCount += 1;
      if (lng < minLng) minLng = lng;
      if (lng > maxLng) maxLng = lng;
      if (lat < minLat) minLat = lat;
      if (lat > maxLat) maxLat = lat;
    }
  }

  const errors: string[] = [];
  const warnings: string[] = [];

  if (
    minLng < KAKINADA_WGS84_BOUNDS.minLng ||
    maxLng > KAKINADA_WGS84_BOUNDS.maxLng ||
    minLat < KAKINADA_WGS84_BOUNDS.minLat ||
    maxLat > KAKINADA_WGS84_BOUNDS.maxLat
  ) {
    errors.push(
      `Geometry bounding box [${minLng.toFixed(4)}, ${minLat.toFixed(4)}, ${maxLng.toFixed(4)}, ${maxLat.toFixed(4)}] falls outside plausible Kakinada Municipal Corporation WGS84 bounds ([${KAKINADA_WGS84_BOUNDS.minLng}, ${KAKINADA_WGS84_BOUNDS.minLat}, ${KAKINADA_WGS84_BOUNDS.maxLng}, ${KAKINADA_WGS84_BOUNDS.maxLat}]).`
    );
  }

  const lngSpan = maxLng - minLng;
  const latSpan = maxLat - minLat;
  if (lngSpan === 0 || latSpan === 0) {
    errors.push("Degenerate zero-width or zero-height polygon ring detected.");
  } else if (lngSpan < 0.0005 || latSpan < 0.0005) {
    warnings.push(
      "Polygon span is very small (< ~55 m); verify whether this is a sliver polygon."
    );
  }

  if (vertexCount < 4) {
    errors.push("Geometry contains too few vertices.");
  }

  return {
    ok: errors.length === 0,
    geometry: errors.length === 0 ? geometry : null,
    errors,
    warnings,
    bbox: [minLng, minLat, maxLng, maxLat],
    vertexCount,
  };
}

export const submitCandidateWardBoundarySchema = z.object({
  wardId: uuidSchema,
  geojson: wardBoundaryGeoJsonGeometrySchema,
  sourceType: z.enum(GEOGRAPHY_SOURCE_TYPES),
  sourceDocument: z.string().trim().min(3).max(250),
  sourceUrl: z.string().trim().url().max(500).optional(),
  sourceDate: z
    .string()
    .regex(/^\d{4}-\d{2}-\d{2}$/, "Date must use YYYY-MM-DD format.")
    .optional(),
  digitizationMethod: z.string().trim().min(3).max(120),
  positionalAccuracyM: z.number().min(0).max(5000).optional(),
  confidenceLevel: z.enum(BOUNDARY_CONFIDENCE_LEVELS),
  notes: z.string().trim().max(1000).optional(),
  sourceId: uuidSchema.optional(),
  submitForReview: z.boolean().default(false),
});

export const reviewWardBoundarySchema = z
  .object({
    versionId: uuidSchema,
    action: z.enum(GEOGRAPHY_APPROVAL_ACTIONS),
    notes: z.string().trim().max(1000).optional(),
  })
  .superRefine((val, ctx) => {
    if (
      val.action === "rejected" &&
      (!val.notes || val.notes.trim().length < 5)
    ) {
      ctx.addIssue({
        code: z.ZodIssueCode.custom,
        message: "Rejection requires explanatory notes of at least 5 characters.",
        path: ["notes"],
      });
    }
  });

export const geographySourceSchema = z.object({
  sourceName: z.string().trim().min(3).max(250),
  publishingAuthority: z.string().trim().min(2).max(200),
  sourceType: z.enum(GEOGRAPHY_SOURCE_TYPES),
  sourceUrl: z.string().trim().url().max(500).optional(),
  publicationDate: z
    .string()
    .regex(/^\d{4}-\d{2}-\d{2}$/)
    .optional(),
  documentVersion: z.string().trim().max(100).optional(),
  isOfficial: z.boolean().default(false),
  limitations: z.string().trim().max(1500).optional(),
  notes: z.string().trim().max(1500).optional(),
  verificationStatus: z.enum(BOUNDARY_VERIFICATION_STATUSES).optional(),
});
