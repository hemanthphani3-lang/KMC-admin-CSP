import React, { useEffect, useMemo, useRef, useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { Link } from "react-router-dom";
import maplibregl from "maplibre-gl";
import "maplibre-gl/dist/maplibre-gl.css";
import {
  REPORT_PRIORITIES,
  REPORT_STATUSES,
  isOfficialBoundaryConfirmed,
  type BoundaryVerificationStatus,
  type ReportPriority,
  type ReportStatus,
} from "@kmc/shared-types";
import { getSupabaseClient, invokeEdgeFunction } from "@/lib/supabase";
import { useSanitationTeams, useWardSummaries, useWasteCategories } from "@/lib/queries";
import {
  formatDateTime,
  PRIORITY_BADGE_CLASSES,
  STATUS_BADGE_CLASSES,
  STATUS_LABELS,
} from "@/lib/utils";
import {
  Alert,
  Badge,
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  DataState,
  Select,
} from "@/components/ui/primitives";

interface GeoJsonGeometry {
  type: string;
  coordinates: unknown;
}

interface GeoJsonFeature {
  type: "Feature";
  geometry: GeoJsonGeometry;
  properties: Record<string, unknown>;
}

interface GeoJsonFeatureCollection {
  type: "FeatureCollection";
  features: GeoJsonFeature[];
}

interface GisWardRow {
  ward_id: string;
  ward_code: string;
  ward_number?: number | null;
  ward_name_en: string;
  official_name?: string | null;
  description?: string | null;
  boundary_status: "unconfirmed" | "pending_verification" | "verified_official";
  verification_status?: BoundaryVerificationStatus;
  is_authoritative: boolean;
  geography_source: string;
  active_boundary_version_id?: string | null;
  missing_geometry?: boolean;
  boundary_geojson: GeoJsonGeometry | null;
  centroid_lat: number | null;
  centroid_lng: number | null;
}

interface GisPointRow {
  report_id: string;
  tracking_number: string;
  status: ReportStatus;
  priority: ReportPriority;
  category_id: string;
  category_code: string;
  category_name_en: string;
  ward_id: string | null;
  ward_code: string | null;
  geography_confirmed: boolean;
  out_of_jurisdiction: boolean;
  lat: number;
  lng: number;
  location_accuracy_m: number | null;
  location_source: string;
  submitted_at: string;
  sla_due_at: string | null;
  version: number;
}

interface HotspotRow {
  cluster_id: number;
  report_count: number;
  center_lat: number;
  center_lng: number;
  ward_id: string | null;
}

export function GisControlRoomPage() {
  const qc = useQueryClient();
  const mapContainerRef = useRef<HTMLDivElement | null>(null);
  const mapRef = useRef<maplibregl.Map | null>(null);

  const [statusFilter, setStatusFilter] = useState<ReportStatus | "">("");
  const [categoryFilter, setCategoryFilter] = useState("");
  const [priorityFilter, setPriorityFilter] = useState<ReportPriority | "">("");
  const [daysFilter, setDaysFilter] = useState(30);
  const [showHotspots, setShowHotspots] = useState(true);
  const [selectedPoint, setSelectedPoint] = useState<GisPointRow | null>(null);
  const [assignTeamId, setAssignTeamId] = useState("");
  const [actionMsg, setActionMsg] = useState<string | null>(null);

  const categoriesQuery = useWasteCategories();
  const teamsQuery = useSanitationTeams();
  const wardSummariesQuery = useWardSummaries(daysFilter);

  const wardsGeoQuery = useQuery({
    queryKey: ["gis-ward-geojson"],
    queryFn: async (): Promise<GisWardRow[]> => {
      const { data, error } = await getSupabaseClient().rpc("get_gis_ward_geojson");
      if (error) throw new Error(error.message);
      return (data ?? []) as GisWardRow[];
    },
  });

  const pointsQuery = useQuery({
    queryKey: ["gis-complaint-points", statusFilter, categoryFilter, priorityFilter, daysFilter],
    queryFn: async (): Promise<GisPointRow[]> => {
      const to = new Date();
      const from = new Date(to.getTime() - daysFilter * 86400 * 1000);
      const { data, error } = await getSupabaseClient().rpc("get_gis_complaint_points", {
        p_status: statusFilter || null,
        p_category_id: categoryFilter || null,
        p_priority: priorityFilter || null,
        p_from: from.toISOString(),
        p_to: to.toISOString(),
        p_ward_id: null,
      });
      if (error) throw new Error(error.message);
      return (data ?? []) as GisPointRow[];
    },
  });

  const hotspotsQuery = useQuery({
    queryKey: ["gis-repeat-hotspots", daysFilter],
    queryFn: async (): Promise<HotspotRow[]> => {
      const { data, error } = await getSupabaseClient().rpc("get_repeat_location_hotspots", {
        p_radius_m: 50,
        p_min_count: 3,
        p_days: daysFilter,
      });
      if (error) throw new Error(error.message);
      return (data ?? []) as HotspotRow[];
    },
  });

  const geoAssignMutation = useMutation({
    mutationFn: async (input: { reportId: string; version: number; teamId: string }) => {
      return invokeEdgeFunction<{ succeeded: number; failed: number; results: Array<{ message?: string }> }>(
        "assign-complaint",
        {
          items: [
            {
              reportId: input.reportId,
              expectedReportVersion: input.version,
              teamId: input.teamId,
              instructions: "Assigned from GIS Control Room",
            },
          ],
        }
      );
    },
    onSuccess: (res) => {
      if (res.succeeded > 0) {
        setActionMsg("Complaint assigned to sanitation team successfully.");
        void qc.invalidateQueries({ queryKey: ["gis-complaint-points"] });
      } else {
        setActionMsg(res.results[0]?.message ?? "Assignment failed.");
      }
    },
    onError: (err) => {
      setActionMsg(err instanceof Error ? err.message : "Assignment request failed.");
    },
  });

  const wardsGeoJson = useMemo<GeoJsonFeatureCollection>(() => {
    const features: GeoJsonFeature[] = [];
    for (const w of wardsGeoQuery.data ?? []) {
      if (!w.boundary_geojson) continue;
      const verificationStatus: BoundaryVerificationStatus =
        w.verification_status ??
        (w.is_authoritative && w.boundary_status === "verified_official"
          ? "municipally_approved"
          : w.boundary_status === "pending_verification"
            ? "needs_review"
            : "draft");
      const isConfirmed = isOfficialBoundaryConfirmed(
        verificationStatus,
        w.boundary_status,
        w.is_authoritative
      );
      features.push({
        type: "Feature",
        geometry: w.boundary_geojson,
        properties: {
          ward_id: w.ward_id,
          ward_code: w.ward_code,
          ward_number: w.ward_number ?? null,
          ward_name_en: w.official_name ?? w.ward_name_en,
          boundary_status: w.boundary_status,
          verification_status: verificationStatus,
          is_authoritative: w.is_authoritative,
          is_confirmed: isConfirmed,
        },
      });
    }
    return { type: "FeatureCollection", features };
  }, [wardsGeoQuery.data]);

  const pointsGeoJson = useMemo<GeoJsonFeatureCollection>(() => {
    const features: GeoJsonFeature[] = (pointsQuery.data ?? []).map((p) => ({
      type: "Feature",
      geometry: { type: "Point", coordinates: [p.lng, p.lat] },
      properties: {
        report_id: p.report_id,
        tracking_number: p.tracking_number,
        status: p.status,
        priority: p.priority,
      },
    }));
    return { type: "FeatureCollection", features };
  }, [pointsQuery.data]);

  useEffect(() => {
    if (!mapContainerRef.current || mapRef.current) return;
    try {
      const map = new maplibregl.Map({
        container: mapContainerRef.current,
        style: {
          version: 8,
          sources: {
            osm: {
              type: "raster",
              tiles: ["https://tile.openstreetmap.org/{z}/{x}/{y}.png"],
              tileSize: 256,
              attribution: "Base tiles © OpenStreetMap contributors (not official KMC boundaries)",
            },
          },
          layers: [{ id: "osm-base", type: "raster", source: "osm" }],
        },
        center: [82.2475, 16.9891],
        zoom: 12,
      });
      map.addControl(new maplibregl.NavigationControl(), "top-right");

      map.on("load", () => {
        map.addSource("wards-src", { type: "geojson", data: wardsGeoJson });
        map.addLayer({
          id: "wards-fill",
          type: "fill",
          source: "wards-src",
          paint: {
            "fill-color": ["case", ["get", "is_confirmed"], "#0f766e", "#d97706"],
            "fill-opacity": 0.14,
          },
        });
        map.addLayer({
          id: "wards-outline",
          type: "line",
          source: "wards-src",
          paint: {
            "line-color": ["case", ["get", "is_confirmed"], "#0f4c5c", "#b45309"],
            "line-width": 2,
          },
        });

        map.addSource("complaints-src", {
          type: "geojson",
          data: pointsGeoJson,
          cluster: true,
          clusterMaxZoom: 14,
          clusterRadius: 48,
        });

        map.addLayer({
          id: "complaint-heatmap",
          type: "heatmap",
          source: "complaints-src",
          layout: { visibility: showHotspots ? "visible" : "none" },
          paint: {
            "heatmap-intensity": 0.8,
            "heatmap-radius": 24,
            "heatmap-opacity": 0.45,
          },
        });

        map.addLayer({
          id: "complaint-clusters",
          type: "circle",
          source: "complaints-src",
          filter: ["has", "point_count"],
          paint: {
            "circle-color": "#0f4c5c",
            "circle-radius": ["step", ["get", "point_count"], 16, 15, 22, 50, 28],
            "circle-stroke-width": 2,
            "circle-stroke-color": "#ffffff",
          },
        });

        map.addLayer({
          id: "complaint-unclustered",
          type: "circle",
          source: "complaints-src",
          filter: ["!", ["has", "point_count"]],
          paint: {
            "circle-color": [
              "match",
              ["get", "priority"],
              "critical",
              "#be123c",
              "high",
              "#d97706",
              "medium",
              "#0284c7",
              "#475569",
            ],
            "circle-radius": 7,
            "circle-stroke-width": 1.5,
            "circle-stroke-color": "#ffffff",
          },
        });

        map.on("click", "complaint-unclustered", (e) => {
          const feature = e.features?.[0];
          const reportId = feature?.properties?.report_id as string | undefined;
          if (reportId) {
            const found = (pointsQuery.data ?? []).find((pt) => pt.report_id === reportId);
            if (found) setSelectedPoint(found);
          }
        });
      });

      mapRef.current = map;
      return () => {
        map.remove();
        mapRef.current = null;
      };
    } catch {
      // Headless / WebGL-disabled environment handled gracefully
    }
  }, []);

  useEffect(() => {
    const map = mapRef.current;
    if (!map || !map.isStyleLoaded()) return;
    const wardSrc = map.getSource("wards-src") as maplibregl.GeoJSONSource | undefined;
    wardSrc?.setData(wardsGeoJson);
    const ptsSrc = map.getSource("complaints-src") as maplibregl.GeoJSONSource | undefined;
    ptsSrc?.setData(pointsGeoJson);
    if (map.getLayer("complaint-heatmap")) {
      map.setLayoutProperty("complaint-heatmap", "visibility", showHotspots ? "visible" : "none");
    }
  }, [wardsGeoJson, pointsGeoJson, showHotspots]);

  const wardsGeo = wardsGeoQuery.data ?? [];
  const totalWardsCount = wardsGeo.length;
  const mappedPolygonsCount = wardsGeo.filter(
    (w) => w.boundary_geojson !== null && !w.missing_geometry
  ).length;
  const approvedPolygonsCount = wardsGeo.filter((w) => {
    const verStatus: BoundaryVerificationStatus =
      w.verification_status ??
      (w.is_authoritative && w.boundary_status === "verified_official"
        ? "municipally_approved"
        : "draft");
    return (
      w.boundary_geojson !== null &&
      isOfficialBoundaryConfirmed(verStatus, w.boundary_status, w.is_authoritative)
    );
  }).length;
  const missingPolygonsCount = Math.max(totalWardsCount - mappedPolygonsCount, 0);
  const hasUnconfirmedWards =
    wardsGeo.some((w) => !w.is_authoritative) || missingPolygonsCount > 0;

  return (
    <div className="space-y-5">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h1 className="text-xl font-semibold text-slate-900">GIS Control Room</h1>
          <p className="text-xs text-slate-500">
            PostGIS spatial monitoring, clustering, hotspot detection, and ward boundary overlays.
          </p>
          <p className="mt-1 text-[11px] font-medium text-slate-600 tabular-nums">
            Mapped Polygons: {mappedPolygonsCount}/{totalWardsCount} · Official Approved:{" "}
            {approvedPolygonsCount}/{totalWardsCount} · Unavailable Geometry:{" "}
            {missingPolygonsCount}
          </p>
        </div>
        <div className="flex flex-wrap gap-2">
          <Link
            to="/wards"
            className="inline-flex h-8 items-center rounded-[5px] border border-slate-300 bg-white px-3 text-xs font-medium text-slate-800 hover:bg-slate-50"
          >
            66-Ward Governance
          </Link>
          <Button
            variant={showHotspots ? "primary" : "outline"}
            size="sm"
            onClick={() => setShowHotspots((v) => !v)}
          >
            {showHotspots ? "Hotspot Layer: ON" : "Hotspot Layer: OFF"}
          </Button>
        </div>
      </div>

      {hasUnconfirmedWards && (
        <Alert variant="warning" title="Unconfirmed Ward Geography Active">
          {missingPolygonsCount > 0
            ? `${missingPolygonsCount} of ${totalWardsCount} ward boundary polygons are unavailable pending AP Gazette (21 Oct 2026) / KMC GIS ingestion. `
            : ""}
          Any non-authoritative polygons are marked <code>unconfirmed</code>. OpenStreetMap
          basemap tiles are for spatial context only and are never treated as official KMC
          boundaries.{" "}
          <Link to="/wards" className="font-semibold underline">
            Open 66-Ward Register &amp; Boundary Governance
          </Link>
        </Alert>
      )}

      {/* Filter Bar */}
      <Card>
        <CardContent className="grid gap-3 p-4 sm:grid-cols-2 lg:grid-cols-4">
          <Select
            aria-label="Filter by status"
            value={statusFilter}
            onChange={(e) => setStatusFilter(e.target.value as ReportStatus | "")}
          >
            <option value="">All Statuses</option>
            {REPORT_STATUSES.map((s) => (
              <option key={s} value={s}>
                {STATUS_LABELS[s]}
              </option>
            ))}
          </Select>

          <Select
            aria-label="Filter by category"
            value={categoryFilter}
            onChange={(e) => setCategoryFilter(e.target.value)}
          >
            <option value="">All Categories</option>
            {(categoriesQuery.data ?? []).map((c) => (
              <option key={c.id} value={c.id}>
                {c.name_en}
              </option>
            ))}
          </Select>

          <Select
            aria-label="Filter by priority"
            value={priorityFilter}
            onChange={(e) => setPriorityFilter(e.target.value as ReportPriority | "")}
          >
            <option value="">All Priorities</option>
            {REPORT_PRIORITIES.map((p) => (
              <option key={p} value={p}>
                {p.toUpperCase()}
              </option>
            ))}
          </Select>

          <Select
            aria-label="Filter by time window"
            value={String(daysFilter)}
            onChange={(e) => setDaysFilter(Number(e.target.value))}
          >
            <option value="7">Last 7 days</option>
            <option value="30">Last 30 days</option>
            <option value="90">Last 90 days</option>
          </Select>
        </CardContent>
      </Card>

      <div className="grid gap-5 lg:grid-cols-3">
        {/* MapLibre Canvas */}
        <Card className="lg:col-span-2 overflow-hidden">
          <CardHeader className="flex flex-row items-center justify-between py-3">
            <CardTitle>Spatial Map ({pointsQuery.data?.length ?? 0} reports loaded)</CardTitle>
            <span className="text-[11px] text-slate-500">Click any marker to inspect or assign</span>
          </CardHeader>
          <div
            ref={mapContainerRef}
            data-testid="gis-map-canvas"
            className="h-[460px] w-full bg-slate-100"
          />
        </Card>

        {/* Inspector & Geo Assignment */}
        <div className="space-y-5">
          <Card>
            <CardHeader>
              <CardTitle>Selected Complaint Inspector</CardTitle>
            </CardHeader>
            <CardContent className="space-y-3 text-xs">
              {actionMsg && <Alert variant="info">{actionMsg}</Alert>}
              {!selectedPoint ? (
                <p className="text-slate-500">
                  Select a marker on the map or click a point in the list below to view coordinates,
                  geographic confirmation status, and perform direct assignment.
                </p>
              ) : (
                <div className="space-y-3">
                  <div className="flex items-center justify-between">
                    <span className="font-mono text-sm font-semibold">
                      {selectedPoint.tracking_number}
                    </span>
                    <Badge className={STATUS_BADGE_CLASSES[selectedPoint.status]}>
                      {STATUS_LABELS[selectedPoint.status]}
                    </Badge>
                  </div>
                  <div className="space-y-1 text-slate-600 tabular-nums">
                    <p>Category: {selectedPoint.category_name_en}</p>
                    <p>
                      Coords: {selectedPoint.lat.toFixed(5)}, {selectedPoint.lng.toFixed(5)} (
                      {selectedPoint.location_source})
                    </p>
                    <p>
                      Ward: {selectedPoint.ward_code ?? "Unassigned"} ·{" "}
                      {selectedPoint.geography_confirmed ? "Confirmed GIS" : "Unconfirmed Geography"}
                    </p>
                    <p>Submitted: {formatDateTime(selectedPoint.submitted_at)}</p>
                  </div>

                  {selectedPoint.status === "verified" && (
                    <div className="space-y-2 border-t border-slate-100 pt-3">
                      <Select
                        aria-label="Select team for geographic assignment"
                        value={assignTeamId}
                        onChange={(e) => setAssignTeamId(e.target.value)}
                      >
                        <option value="">Choose sanitation team...</option>
                        {(teamsQuery.data ?? []).map((t) => (
                          <option key={t.id} value={t.id}>
                            {t.team_code} — {t.team_name}
                          </option>
                        ))}
                      </Select>
                      <Button
                        size="sm"
                        className="w-full"
                        disabled={!assignTeamId || geoAssignMutation.isPending}
                        onClick={() =>
                          geoAssignMutation.mutate({
                            reportId: selectedPoint.report_id,
                            version: selectedPoint.version,
                            teamId: assignTeamId,
                          })
                        }
                      >
                        Assign Selected Team
                      </Button>
                    </div>
                  )}
                </div>
              )}
            </CardContent>
          </Card>

          <Card>
            <CardHeader>
              <CardTitle>Repeat-Location Hotspots (50m radius)</CardTitle>
            </CardHeader>
            <CardContent>
              <DataState
                isLoading={hotspotsQuery.isLoading}
                error={hotspotsQuery.error}
                isEmpty={(hotspotsQuery.data?.length ?? 0) === 0}
                emptyTitle="No repeat hotspots detected"
                emptyDescription="Minimum 3 reports within 50m required to flag a hotspot."
              >
                <ul className="divide-y divide-slate-100 text-xs tabular-nums">
                  {(hotspotsQuery.data ?? []).map((h) => (
                    <li key={h.cluster_id} className="flex items-center justify-between py-2">
                      <span>
                        Cluster #{h.cluster_id} ({h.center_lat.toFixed(4)}, {h.center_lng.toFixed(4)})
                      </span>
                      <Badge className="border-rose-200 bg-rose-50 text-rose-800">
                        {h.report_count} reports
                      </Badge>
                    </li>
                  ))}
                </ul>
              </DataState>
            </CardContent>
          </Card>
        </div>
      </div>

      {/* Ward Summary Table & Clickable Spatial List */}
      <Card>
        <CardHeader>
          <CardTitle>Spatial Complaint Coordinates & Ward Density</CardTitle>
        </CardHeader>
        <CardContent>
          <DataState
            isLoading={pointsQuery.isLoading || wardSummariesQuery.isLoading}
            error={pointsQuery.error ?? wardSummariesQuery.error}
            isEmpty={(pointsQuery.data?.length ?? 0) === 0}
            emptyTitle="No geolocated reports match active filters"
          >
            <div className="overflow-x-auto">
              <table className="w-full text-left text-xs">
                <thead className="border-b border-slate-200 text-slate-500">
                  <tr>
                    <th className="py-2 pr-3 font-medium">Tracking #</th>
                    <th className="py-2 pr-3 font-medium">Category</th>
                    <th className="py-2 pr-3 font-medium">Ward / GIS Status</th>
                    <th className="py-2 pr-3 font-medium">Priority</th>
                    <th className="py-2 pr-3 font-medium">Status</th>
                    <th className="py-2 font-medium">Action</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-slate-100 tabular-nums">
                  {(pointsQuery.data ?? []).slice(0, 25).map((pt) => (
                    <tr key={pt.report_id}>
                      <td className="py-2 pr-3 font-mono font-semibold">{pt.tracking_number}</td>
                      <td className="py-2 pr-3">{pt.category_name_en}</td>
                      <td className="py-2 pr-3">
                        {pt.ward_code ?? "Unassigned"}{" "}
                        {!pt.geography_confirmed && (
                          <Badge className="ml-1 border-amber-200 bg-amber-50 text-amber-800">
                            unconfirmed
                          </Badge>
                        )}
                      </td>
                      <td className="py-2 pr-3">
                        <Badge className={PRIORITY_BADGE_CLASSES[pt.priority]}>{pt.priority}</Badge>
                      </td>
                      <td className="py-2 pr-3">
                        <Badge className={STATUS_BADGE_CLASSES[pt.status]}>
                          {STATUS_LABELS[pt.status]}
                        </Badge>
                      </td>
                      <td className="py-2">
                        <Button variant="ghost" size="sm" onClick={() => setSelectedPoint(pt)}>
                          Focus
                        </Button>
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </DataState>
        </CardContent>
      </Card>
    </div>
  );
}
