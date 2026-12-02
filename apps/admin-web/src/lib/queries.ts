import { useQuery } from "@tanstack/react-query";
import { getSupabaseClient } from "./supabase";
import type {
  OperationalKpis,
  ReportPriority,
  ReportStatus,
  BoundaryStatusType,
} from "@kmc/shared-types";

export interface WasteReportRow {
  id: string;
  tracking_number: string;
  reporter_id: string;
  category_id: string;
  status: ReportStatus;
  priority: ReportPriority;
  description: string | null;
  landmark_text: string | null;
  ward_id: string | null;
  locality_id: string | null;
  geography_confirmed: boolean;
  out_of_jurisdiction: boolean;
  location_accuracy_m: number | null;
  location_source: string;
  canonical_report_id: string | null;
  active_assignment_id: string | null;
  reopen_count: number;
  rework_count: number;
  sla_due_at: string | null;
  submitted_at: string;
  verified_at: string | null;
  assigned_at: string | null;
  resolved_at: string | null;
  version: number;
  waste_categories?: { code: string; name_en: string; name_te: string } | null;
  wards?: { ward_code: string; ward_name_en: string; boundary_status: BoundaryStatusType } | null;
}

export interface WardSummaryRow {
  ward_id: string;
  ward_code: string;
  ward_name_en: string;
  boundary_status: BoundaryStatusType;
  is_authoritative: boolean;
  total_reports: number;
  open_backlog: number;
  overdue_reports: number;
  resolved_reports: number;
  data_freshness_at: string;
}

export interface WardGeoRow {
  id: string;
  ward_code: string;
  ward_name_en: string;
  ward_name_te: string | null;
  zone_name: string | null;
  geography_source: string;
  boundary_status: BoundaryStatusType;
  is_authoritative: boolean;
  is_active: boolean;
  boundary_geojson: unknown;
  centroid_geojson: unknown;
}

export function useOperationalKpis(wardId?: string, days = 30) {
  return useQuery({
    queryKey: ["operational-kpis", wardId ?? "all", days],
    queryFn: async (): Promise<OperationalKpis | null> => {
      const to = new Date();
      const from = new Date(to.getTime() - days * 86400 * 1000);
      const { data, error } = await getSupabaseClient().rpc("get_operational_kpis", {
        p_from: from.toISOString(),
        p_to: to.toISOString(),
        p_ward_id: wardId ?? null,
      });
      if (error) throw new Error(error.message);
      const row = Array.isArray(data) ? data[0] : data;
      if (!row) return null;
      return {
        totalReports: Number(row.total_reports ?? 0),
        verifiedReports: Number(row.verified_reports ?? 0),
        resolutionRate: row.resolution_rate !== null ? Number(row.resolution_rate) : null,
        medianResolutionMinutes:
          row.median_resolution_minutes !== null ? Number(row.median_resolution_minutes) : null,
        p90ResolutionMinutes:
          row.p90_resolution_minutes !== null ? Number(row.p90_resolution_minutes) : null,
        overdueReports: Number(row.overdue_reports ?? 0),
        reopenedRate: row.reopened_rate !== null ? Number(row.reopened_rate) : null,
        reworkRate: row.rework_rate !== null ? Number(row.rework_rate) : null,
        medianAssignmentToStartMinutes:
          row.median_assignment_to_start_minutes !== null
            ? Number(row.median_assignment_to_start_minutes)
            : null,
        medianCompletionToVerificationMinutes:
          row.median_completion_to_verification_minutes !== null
            ? Number(row.median_completion_to_verification_minutes)
            : null,
        repeatHotspotRate: null,
        windowStart: row.window_start,
        windowEnd: row.window_end,
        dataFreshnessAt: row.data_freshness_at,
      };
    },
  });
}

export function useWardSummaries(days = 30) {
  return useQuery({
    queryKey: ["ward-summaries", days],
    queryFn: async (): Promise<WardSummaryRow[]> => {
      const to = new Date();
      const from = new Date(to.getTime() - days * 86400 * 1000);
      const { data, error } = await getSupabaseClient().rpc("get_ward_complaint_summary", {
        p_from: from.toISOString(),
        p_to: to.toISOString(),
      });
      if (error) throw new Error(error.message);
      return (data ?? []) as WardSummaryRow[];
    },
  });
}

export function useWasteReports(filters?: {
  status?: ReportStatus | "";
  priority?: ReportPriority | "";
  wardId?: string;
  categoryId?: string;
  limit?: number;
}) {
  return useQuery({
    queryKey: ["waste-reports", filters],
    queryFn: async (): Promise<WasteReportRow[]> => {
      let q = getSupabaseClient()
        .from("waste_reports")
        .select(
          "id, tracking_number, reporter_id, category_id, status, priority, description, landmark_text, ward_id, locality_id, geography_confirmed, out_of_jurisdiction, location_accuracy_m, location_source, canonical_report_id, active_assignment_id, reopen_count, rework_count, sla_due_at, submitted_at, verified_at, assigned_at, resolved_at, version, waste_categories(code, name_en, name_te), wards(ward_code, ward_name_en, boundary_status)"
        )
        .is("soft_deleted_at", null)
        .order("submitted_at", { ascending: false })
        .limit(filters?.limit ?? 200);

      if (filters?.status) q = q.eq("status", filters.status);
      if (filters?.priority) q = q.eq("priority", filters.priority);
      if (filters?.wardId) q = q.eq("ward_id", filters.wardId);
      if (filters?.categoryId) q = q.eq("category_id", filters.categoryId);

      const { data, error } = await q;
      if (error) throw new Error(error.message);
      return (data ?? []) as unknown as WasteReportRow[];
    },
  });
}

export interface WardRecordRow {
  id: string;
  ward_code: string;
  ward_number: number | null;
  ward_name_en: string;
  ward_name_te: string | null;
  official_name: string | null;
  zone_name: string | null;
  description: string | null;
  north_boundary: string | null;
  south_boundary: string | null;
  east_boundary: string | null;
  west_boundary: string | null;
  delimitation_version: string | null;
  geography_source: string;
  source_id: string | null;
  boundary_status: "unconfirmed" | "pending_verification" | "verified_official";
  verification_status:
    | "not_started"
    | "researching"
    | "draft"
    | "needs_review"
    | "verified_against_source"
    | "municipally_approved"
    | "rejected"
    | "superseded";
  is_authoritative: boolean;
  is_active: boolean;
  active_boundary_version_id: string | null;
  version: number;
  updated_at: string;
}

export interface GeographySourceRow {
  id: string;
  source_name: string;
  publishing_authority: string;
  source_type: string;
  source_url: string | null;
  publication_date: string | null;
  downloaded_at: string | null;
  document_version: string | null;
  file_hash: string | null;
  is_official: boolean;
  limitations: string | null;
  notes: string | null;
  created_at: string;
}

export interface WardBoundaryVersionRow {
  id: string;
  ward_id: string;
  version_number: number;
  geography_source: string;
  boundary_status: "unconfirmed" | "pending_verification" | "verified_official";
  verification_status:
    | "not_started"
    | "researching"
    | "draft"
    | "needs_review"
    | "verified_against_source"
    | "municipally_approved"
    | "rejected"
    | "superseded";
  is_authoritative: boolean;
  source_type: string | null;
  source_document: string | null;
  source_url: string | null;
  source_date: string | null;
  digitization_method: string | null;
  positional_accuracy_m: number | null;
  confidence_level: string | null;
  validation_report: Record<string, unknown> | null;
  created_at: string;
  reviewed_at: string | null;
  approved_at: string | null;
}

export interface GeographyApprovalRow {
  id: string;
  ward_boundary_version_id: string;
  ward_id: string;
  action: string;
  previous_status: string | null;
  new_status: string;
  reviewer_id: string | null;
  reviewer_role: string | null;
  notes: string | null;
  created_at: string;
}

export interface GisWardGeoRow {
  ward_id: string;
  ward_code: string;
  ward_number?: number | null;
  ward_name_en: string;
  official_name?: string | null;
  description?: string | null;
  boundary_status: "unconfirmed" | "pending_verification" | "verified_official";
  verification_status?:
    | "not_started"
    | "researching"
    | "draft"
    | "needs_review"
    | "verified_against_source"
    | "municipally_approved"
    | "rejected"
    | "superseded";
  is_authoritative: boolean;
  geography_source: string;
  active_boundary_version_id?: string | null;
  missing_geometry?: boolean;
  boundary_geojson: { type: string; coordinates: unknown } | null;
  centroid_lat: number | null;
  centroid_lng: number | null;
}

export function useWards() {
  return useQuery({
    queryKey: ["wards"],
    queryFn: async () => {
      const { data, error } = await getSupabaseClient()
        .from("wards")
        .select(
          "id, ward_code, ward_number, ward_name_en, ward_name_te, official_name, zone_name, description, north_boundary, south_boundary, east_boundary, west_boundary, delimitation_version, geography_source, source_id, boundary_status, verification_status, is_authoritative, is_active, active_boundary_version_id, version, updated_at"
        )
        .order("ward_number", { ascending: true, nullsFirst: false })
        .order("ward_code", { ascending: true });
      if (error) throw new Error(error.message);
      return (data ?? []) as WardRecordRow[];
    },
  });
}

export function useWasteCategories() {
  return useQuery({
    queryKey: ["waste-categories"],
    queryFn: async () => {
      const { data, error } = await getSupabaseClient()
        .from("waste_categories")
        .select("id, code, name_en, name_te, default_priority, requires_photo, is_active, sort_order")
        .order("sort_order", { ascending: true });
      if (error) throw new Error(error.message);
      return data ?? [];
    },
  });
}

export function useSanitationTeams() {
  return useQuery({
    queryKey: ["sanitation-teams"],
    queryFn: async () => {
      const { data, error } = await getSupabaseClient()
        .from("sanitation_teams")
        .select("id, team_code, team_name, ward_id, supervisor_id, is_active, wards(ward_code, ward_name_en)")
        .order("team_code", { ascending: true });
      if (error) throw new Error(error.message);
      return data ?? [];
    },
  });
}

export function useGisWardsGeo() {
  return useQuery({
    queryKey: ["gis", "wards-geojson"],
    queryFn: async () => {
      const { data, error } = await getSupabaseClient().rpc("get_gis_ward_geojson");
      if (error) throw new Error(error.message);
      return (data ?? []) as GisWardGeoRow[];
    },
  });
}

export function useGeographySources() {
  return useQuery({
    queryKey: ["geography-sources"],
    queryFn: async () => {
      const { data, error } = await getSupabaseClient()
        .from("geography_sources")
        .select(
          "id, source_name, publishing_authority, source_type, source_url, publication_date, downloaded_at, document_version, file_hash, is_official, limitations, notes, created_at"
        )
        .order("publication_date", { ascending: false, nullsFirst: false });
      if (error) throw new Error(error.message);
      return (data ?? []) as GeographySourceRow[];
    },
  });
}

export function useWardBoundaryVersions(wardId?: string) {
  return useQuery({
    queryKey: ["ward-boundary-versions", wardId ?? "all"],
    queryFn: async () => {
      let query = getSupabaseClient()
        .from("ward_boundary_versions")
        .select(
          "id, ward_id, version_number, geography_source, boundary_status, verification_status, is_authoritative, source_type, source_document, source_url, source_date, digitization_method, positional_accuracy_m, confidence_level, validation_report, created_at, reviewed_at, approved_at"
        )
        .order("created_at", { ascending: false })
        .limit(100);
      if (wardId) {
        query = query.eq("ward_id", wardId);
      }
      const { data, error } = await query;
      if (error) throw new Error(error.message);
      return (data ?? []) as WardBoundaryVersionRow[];
    },
  });
}

export function useGeographyApprovals(wardId?: string) {
  return useQuery({
    queryKey: ["geography-approvals", wardId ?? "all"],
    enabled: Boolean(wardId),
    queryFn: async () => {
      const { data, error } = await getSupabaseClient()
        .from("geography_approvals")
        .select(
          "id, ward_boundary_version_id, ward_id, action, previous_status, new_status, reviewer_id, reviewer_role, notes, created_at"
        )
        .eq("ward_id", wardId!)
        .order("created_at", { ascending: false })
        .limit(50);
      if (error) throw new Error(error.message);
      return (data ?? []) as GeographyApprovalRow[];
    },
  });
}
