import React, { useMemo, useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { Link } from "react-router-dom";
import {
  BOUNDARY_VERIFICATION_STATUSES,
  GEOGRAPHY_SOURCE_TYPES,
  isOfficialBoundaryConfirmed,
  type BoundaryVerificationStatus,
} from "@kmc/shared-types";
import {
  geographySourceSchema,
  wardBoundaryGeoJsonGeometrySchema,
  type WardBoundaryGeoJsonGeometry,
} from "@kmc/validation-schemas";
import { useAdminAuth } from "@/modules/auth/AuthContext";
import { getSupabaseClient } from "@/lib/supabase";
import {
  useGeographyApprovals,
  useGeographySources,
  useGisWardsGeo,
  useWardBoundaryVersions,
  useWards,
  type WardRecordRow,
} from "@/lib/queries";
import { formatDateTime } from "@/lib/utils";
import {
  WardBoundaryGovernancePanel,
  verificationBadgeStyle,
} from "@/modules/geography/WardBoundaryGovernancePanel";
import {
  Alert,
  Badge,
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  DataState,
  Input,
  Select,
} from "@/components/ui/primitives";

export function WardsManagementPage() {
  const qc = useQueryClient();
  const auth = useAdminAuth();
  const wardsQuery = useWards();
  const gisGeoQuery = useGisWardsGeo();
  const sourcesQuery = useGeographySources();

  const [selectedWardId, setSelectedWardId] = useState<string>("");
  const [searchText, setSearchText] = useState("");
  const [statusFilter, setStatusFilter] = useState<BoundaryVerificationStatus | "">("");
  const [missingGeomOnly, setMissingGeomOnly] = useState(false);

  const [showAddSource, setShowAddSource] = useState(false);
  const [srcName, setSrcName] = useState("");
  const [srcAuthority, setSrcAuthority] = useState("");
  const [srcType, setSrcType] = useState<string>("gazette_notification");
  const [srcUrl, setSrcUrl] = useState("");
  const [srcPubDate, setSrcPubDate] = useState("");
  const [srcVersion, setSrcVersion] = useState("");
  const [srcOfficial, setSrcOfficial] = useState(true);
  const [srcLimitations, setSrcLimitations] = useState("");
  const [srcErr, setSrcErr] = useState<string | null>(null);

  const canEditGeography = auth.roles.some((r) =>
    ["super_admin", "commissioner", "sanitation_officer"].includes(r.role)
  );
  const canApproveOfficial = auth.roles.some((r) =>
    ["super_admin", "commissioner"].includes(r.role)
  );

  const geoByWardId = useMemo(() => {
    const map = new Map<
      string,
      { missing: boolean; geometry: WardBoundaryGeoJsonGeometry | null }
    >();
    for (const g of gisGeoQuery.data ?? []) {
      const parsedGeom = g.boundary_geojson
        ? wardBoundaryGeoJsonGeometrySchema.safeParse(g.boundary_geojson)
        : null;
      const geometry = parsedGeom?.success ? parsedGeom.data : null;
      const missing =
        typeof g.missing_geometry === "boolean" ? g.missing_geometry : geometry === null;
      map.set(g.ward_id, { missing, geometry });
    }
    return map;
  }, [gisGeoQuery.data]);

  const hasGeometryForWard = (w: WardRecordRow): boolean => {
    const entry = geoByWardId.get(w.id);
    if (entry) return !entry.missing && entry.geometry !== null;
    return w.is_authoritative || Boolean(w.active_boundary_version_id);
  };

  const wards = wardsQuery.data ?? [];
  const selectedWard =
    wards.find((w) => w.id === selectedWardId) ?? wards[0] ?? null;

  const versionsQuery = useWardBoundaryVersions(selectedWard?.id);
  const approvalsQuery = useGeographyApprovals(selectedWard?.id);

  const filteredWards = useMemo(() => {
    const q = searchText.trim().toLowerCase();
    return wards.filter((w) => {
      if (statusFilter && w.verification_status !== statusFilter) return false;
      if (missingGeomOnly && hasGeometryForWard(w)) return false;
      if (!q) return true;
      return (
        w.ward_code.toLowerCase().includes(q) ||
        w.ward_name_en.toLowerCase().includes(q) ||
        (w.official_name ?? "").toLowerCase().includes(q) ||
        (w.description ?? "").toLowerCase().includes(q) ||
        String(w.ward_number ?? "").includes(q)
      );
    });
  }, [wards, searchText, statusFilter, missingGeomOnly, geoByWardId]);

  const metrics = useMemo(() => {
    let approvedCount = 0;
    let missingGeomCount = 0;
    let inReviewCount = 0;
    for (const w of wards) {
      if (
        isOfficialBoundaryConfirmed(
          w.verification_status,
          w.boundary_status,
          w.is_authoritative
        )
      ) {
        approvedCount += 1;
      }
      if (!hasGeometryForWard(w)) missingGeomCount += 1;
      if (
        w.verification_status === "needs_review" ||
        w.verification_status === "verified_against_source"
      ) {
        inReviewCount += 1;
      }
    }
    return {
      total: wards.length,
      approvedCount,
      missingGeomCount,
      inReviewCount,
    };
  }, [wards, geoByWardId]);

  const addSourceMutation = useMutation({
    mutationFn: async () => {
      const parsed = geographySourceSchema.safeParse({
        sourceName: srcName,
        publishingAuthority: srcAuthority,
        sourceType: srcType,
        sourceUrl: srcUrl.trim() || undefined,
        publicationDate: srcPubDate.trim() || undefined,
        documentVersion: srcVersion.trim() || undefined,
        isOfficial: srcOfficial,
        limitations: srcLimitations.trim() || undefined,
      });
      if (!parsed.success) {
        throw new Error(parsed.error.issues.map((i) => i.message).join(" "));
      }
      const v = parsed.data;
      const { error } = await getSupabaseClient().from("geography_sources").insert({
        source_name: v.sourceName,
        publishing_authority: v.publishingAuthority,
        source_type: v.sourceType,
        source_url: v.sourceUrl ?? null,
        publication_date: v.publicationDate ?? null,
        downloaded_at: new Date().toISOString(),
        document_version: v.documentVersion ?? null,
        is_official: v.isOfficial,
        limitations: v.limitations ?? null,
      });
      if (error) throw new Error(error.message);
    },
    onSuccess: () => {
      setSrcName("");
      setSrcAuthority("");
      setSrcUrl("");
      setSrcPubDate("");
      setSrcVersion("");
      setSrcLimitations("");
      setSrcErr(null);
      setShowAddSource(false);
      void qc.invalidateQueries({ queryKey: ["geography-sources"] });
    },
    onError: (err) => {
      setSrcErr(err instanceof Error ? err.message : "Failed to save source record.");
    },
  });

  const handleExportGeoJson = () => {
    const features = (gisGeoQuery.data ?? [])
      .filter((g) => g.boundary_geojson !== null)
      .map((g) => ({
        type: "Feature",
        geometry: g.boundary_geojson,
        properties: {
          ward_id: g.ward_id,
          ward_number: g.ward_number ?? null,
          ward_code: g.ward_code,
          ward_name_en: g.ward_name_en,
          official_name: g.official_name ?? null,
          boundary_status: g.boundary_status,
          verification_status: g.verification_status ?? g.boundary_status,
          is_authoritative: g.is_authoritative,
          geography_source: g.geography_source,
        },
      }));

    const collection = {
      type: "FeatureCollection",
      metadata: {
        municipality: "Kakinada Municipal Corporation (KMC)",
        delimitation: "66-Ward Delimitation (APSEC 2026 / AP Gazette 21 Oct 2026 pending)",
        exported_at: new Date().toISOString(),
        total_wards_registered: wards.length,
        exported_polygon_features: features.length,
      },
      features,
    };

    const blob = new Blob([JSON.stringify(collection, null, 2)], {
      type: "application/geo+json",
    });
    const url = URL.createObjectURL(blob);
    const a = document.createElement("a");
    a.href = url;
    a.download = "kakinada_wards_export.geojson";
    a.click();
    URL.revokeObjectURL(url);
  };

  const refreshAll = () => {
    void qc.invalidateQueries({ queryKey: ["wards"] });
    void qc.invalidateQueries({ queryKey: ["gis", "wards-geojson"] });
    void qc.invalidateQueries({ queryKey: ["ward-boundary-versions"] });
    void qc.invalidateQueries({ queryKey: ["geography-approvals"] });
  };

  return (
    <div className="space-y-6">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h1 className="text-xl font-semibold text-slate-900">
            66-Ward Register &amp; Municipal Geography Governance
          </h1>
          <p className="text-xs text-slate-500">
            Source-backed KMC ward register, GeoJSON WGS84 ingestion validation, and
            Commissioner approval controls.
          </p>
        </div>
        <div className="flex flex-wrap gap-2">
          <Button variant="outline" size="sm" onClick={handleExportGeoJson}>
            Export GeoJSON ({wards.length - metrics.missingGeomCount}/{wards.length} Mapped)
          </Button>
          <Link
            to="/gis"
            className="inline-flex h-8 items-center rounded-[5px] border border-slate-300 bg-white px-3 text-xs font-medium text-slate-800 hover:bg-slate-50"
          >
            Open GIS Map Control Room
          </Link>
        </div>
      </div>

      <Alert variant="warning" title="Delimitation Provenance & Boundary Integrity Notice">
        APSEC official notifications confirm Kakinada Municipal Corporation consists of{" "}
        <strong>66 wards</strong> for 2026 Phase-II municipal elections. Polygons remain
        unavailable (<code>geometry = NULL</code>) until official AP Gazette (21 Oct 2026) or
        authoritative KMC/CDMA shapefiles are ingested and approved by the Commissioner or Super
        Admin (<code>is_authoritative = true</code>). Draft uploads never bypass governance.
      </Alert>

      <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <Card>
          <CardContent className="p-4">
            <p className="text-xs text-slate-500">Registered Ward Slots</p>
            <p className="mt-1 text-2xl font-semibold tabular-nums text-slate-900">
              {metrics.total}
            </p>
          </CardContent>
        </Card>
        <Card>
          <CardContent className="p-4">
            <p className="text-xs text-slate-500">Missing Polygon Geometry</p>
            <p className="mt-1 text-2xl font-semibold tabular-nums text-amber-700">
              {metrics.missingGeomCount}
            </p>
          </CardContent>
        </Card>
        <Card>
          <CardContent className="p-4">
            <p className="text-xs text-slate-500">Pending Review / Source Check</p>
            <p className="mt-1 text-2xl font-semibold tabular-nums text-sky-700">
              {metrics.inReviewCount}
            </p>
          </CardContent>
        </Card>
        <Card>
          <CardContent className="p-4">
            <p className="text-xs text-slate-500">Municipally Approved Official</p>
            <p className="mt-1 text-2xl font-semibold tabular-nums text-emerald-700">
              {metrics.approvedCount}
            </p>
          </CardContent>
        </Card>
      </div>

      <Card>
        <CardHeader className="flex flex-wrap items-center justify-between gap-2">
          <CardTitle>KMC 66-Ward Delimitation Register ({filteredWards.length})</CardTitle>
          <div className="flex flex-wrap items-center gap-2">
            <Input
              aria-label="Search ward register"
              placeholder="Filter ward #, code, or schedule text..."
              className="h-8 w-56 text-xs"
              value={searchText}
              onChange={(e) => setSearchText(e.target.value)}
            />
            <Select
              aria-label="Filter by verification status"
              className="h-8 w-44 text-xs"
              value={statusFilter}
              onChange={(e) =>
                setStatusFilter(e.target.value as BoundaryVerificationStatus | "")
              }
            >
              <option value="">All Verification States</option>
              {BOUNDARY_VERIFICATION_STATUSES.map((st) => (
                <option key={st} value={st}>
                  {st}
                </option>
              ))}
            </Select>
            <label className="flex items-center gap-1.5 text-xs text-slate-700">
              <input
                type="checkbox"
                checked={missingGeomOnly}
                onChange={(e) => setMissingGeomOnly(e.target.checked)}
              />
              Missing Geometry Only
            </label>
          </div>
        </CardHeader>
        <CardContent>
          <DataState
            isLoading={wardsQuery.isLoading}
            error={wardsQuery.error}
            isEmpty={filteredWards.length === 0}
            emptyTitle="No wards match current filter"
          >
            <div className="max-h-96 overflow-auto">
              <table className="w-full text-left text-xs">
                <thead className="sticky top-0 border-b border-slate-200 bg-white text-slate-500">
                  <tr>
                    <th className="py-2 pr-3">Ward #</th>
                    <th className="py-2 pr-3">Code</th>
                    <th className="py-2 pr-3">Register Name</th>
                    <th className="py-2 pr-3">Verification State</th>
                    <th className="py-2 pr-3">Geometry</th>
                    <th className="py-2 pr-3">Authority</th>
                    <th className="py-2">Action</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-slate-100 tabular-nums">
                  {filteredWards.map((w) => {
                    const hasGeom = hasGeometryForWard(w);
                    const isOfficial = isOfficialBoundaryConfirmed(
                      w.verification_status,
                      w.boundary_status,
                      w.is_authoritative
                    );
                    const isSelected = selectedWard?.id === w.id;
                    return (
                      <tr
                        key={w.id}
                        className={isSelected ? "bg-sky-50/70" : "hover:bg-slate-50"}
                      >
                        <td className="py-2 pr-3 font-semibold">
                          {w.ward_number ?? "-"}
                        </td>
                        <td className="py-2 pr-3 font-mono font-semibold">
                          {w.ward_code}
                        </td>
                        <td className="py-2 pr-3">
                          {w.official_name ?? w.ward_name_en}
                          {w.ward_name_te ? ` (${w.ward_name_te})` : ""}
                        </td>
                        <td className="py-2 pr-3">
                          <Badge className={verificationBadgeStyle(w.verification_status)}>
                            {w.verification_status}
                          </Badge>
                        </td>
                        <td className="py-2 pr-3 text-slate-600">
                          {hasGeom ? "Polygon Stored" : "Unavailable"}
                        </td>
                        <td className="py-2 pr-3">
                          <Badge
                            className={
                              isOfficial
                                ? "border-emerald-300 bg-emerald-50 text-emerald-900"
                                : "border-amber-200 bg-amber-50 text-amber-800"
                            }
                          >
                            {isOfficial ? "Official Approved" : "Unconfirmed"}
                          </Badge>
                        </td>
                        <td className="py-2">
                          <Button
                            size="sm"
                            variant={isSelected ? "primary" : "outline"}
                            onClick={() => setSelectedWardId(w.id)}
                          >
                            {isSelected ? "Inspecting" : "Inspect"}
                          </Button>
                        </td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          </DataState>
        </CardContent>
      </Card>

      {selectedWard && (
        <WardBoundaryGovernancePanel
          ward={selectedWard}
          existingGeometry={geoByWardId.get(selectedWard.id)?.geometry ?? null}
          sources={sourcesQuery.data ?? []}
          versions={versionsQuery.data ?? []}
          approvals={approvalsQuery.data ?? []}
          canEditGeography={canEditGeography}
          canApproveOfficial={canApproveOfficial}
          onSuccess={refreshAll}
        />
      )}

      <Card>
        <CardHeader className="flex flex-wrap items-center justify-between gap-2">
          <CardTitle>
            Verified &amp; Researched Geography Sources ({sourcesQuery.data?.length ?? 0})
          </CardTitle>
          {canApproveOfficial && (
            <Button
              size="sm"
              variant="outline"
              onClick={() => setShowAddSource((v) => !v)}
            >
              {showAddSource ? "Close Source Form" : "Register New Official Source"}
            </Button>
          )}
        </CardHeader>
        <CardContent className="space-y-4">
          {showAddSource && canApproveOfficial && (
            <div className="space-y-3 rounded border border-slate-200 bg-slate-50 p-4">
              {srcErr && <Alert variant="error">{srcErr}</Alert>}
              <div className="grid gap-3 md:grid-cols-3">
                <Input
                  placeholder="Source Title (e.g. AP Gazette No. ...)"
                  value={srcName}
                  onChange={(e) => setSrcName(e.target.value)}
                />
                <Input
                  placeholder="Publishing Authority"
                  value={srcAuthority}
                  onChange={(e) => setSrcAuthority(e.target.value)}
                />
                <Select value={srcType} onChange={(e) => setSrcType(e.target.value)}>
                  {GEOGRAPHY_SOURCE_TYPES.map((st) => (
                    <option key={st} value={st}>
                      {st}
                    </option>
                  ))}
                </Select>
                <Input
                  placeholder="Official URL (https://...)"
                  value={srcUrl}
                  onChange={(e) => setSrcUrl(e.target.value)}
                />
                <Input
                  type="date"
                  value={srcPubDate}
                  onChange={(e) => setSrcPubDate(e.target.value)}
                />
                <Input
                  placeholder="Document / Dataset Version"
                  value={srcVersion}
                  onChange={(e) => setSrcVersion(e.target.value)}
                />
              </div>
              <div className="flex flex-wrap items-center justify-between gap-3">
                <Input
                  className="max-w-xl"
                  placeholder="Known limitations or scope established"
                  value={srcLimitations}
                  onChange={(e) => setSrcLimitations(e.target.value)}
                />
                <div className="flex items-center gap-3">
                  <label className="flex items-center gap-1.5 text-xs">
                    <input
                      type="checkbox"
                      checked={srcOfficial}
                      onChange={(e) => setSrcOfficial(e.target.checked)}
                    />
                    Official Publication
                  </label>
                  <Button
                    size="sm"
                    disabled={addSourceMutation.isPending}
                    onClick={() => addSourceMutation.mutate()}
                  >
                    Save Source
                  </Button>
                </div>
              </div>
            </div>
          )}

          <DataState
            isLoading={sourcesQuery.isLoading}
            error={sourcesQuery.error}
            isEmpty={(sourcesQuery.data?.length ?? 0) === 0}
            emptyTitle="No geography provenance sources recorded"
          >
            <div className="space-y-2 text-xs">
              {(sourcesQuery.data ?? []).map((src) => (
                <div
                  key={src.id}
                  className="rounded border border-slate-200 p-3"
                >
                  <div className="flex flex-wrap items-center justify-between gap-2">
                    <span className="font-semibold text-slate-900">{src.source_name}</span>
                    <div className="flex items-center gap-2">
                      <Badge>{src.source_type}</Badge>
                      <Badge
                        className={
                          src.is_official
                            ? "border-emerald-200 bg-emerald-50 text-emerald-800"
                            : "border-slate-200 bg-slate-100 text-slate-700"
                        }
                      >
                        {src.is_official ? "Official Authority" : "Supporting Ref"}
                      </Badge>
                    </div>
                  </div>
                  <p className="mt-1 text-slate-600">
                    Authority: {src.publishing_authority} · Date:{" "}
                    {src.publication_date ?? "-"} · Version: {src.document_version ?? "-"}
                  </p>
                  {src.limitations && (
                    <p className="mt-1 text-[11px] text-amber-800">
                      Limitations: {src.limitations}
                    </p>
                  )}
                  {src.source_url && (
                    <p className="mt-1 font-mono text-[11px] text-slate-500">
                      {src.source_url}
                    </p>
                  )}
                </div>
              ))}
            </div>
          </DataState>
        </CardContent>
      </Card>
    </div>
  );
}


export function LocalitiesManagementPage() {
  const qc = useQueryClient();
  const wardsQuery = useWards();
  const [wardId, setWardId] = useState("");
  const [nameEn, setNameEn] = useState("");
  const [nameTe, setNameTe] = useState("");
  const [errMsg, setErrMsg] = useState<string | null>(null);

  const localitiesQuery = useQuery({
    queryKey: ["localities"],
    queryFn: async () => {
      const { data, error } = await getSupabaseClient()
        .from("localities")
        .select("id, ward_id, locality_code, locality_name_en, locality_name_te, geography_source, is_authoritative, is_active")
        .order("locality_name_en");
      if (error) throw new Error(error.message);
      return data ?? [];
    },
  });

  const addLocalityMutation = useMutation({
    mutationFn: async () => {
      const { error } = await getSupabaseClient().from("localities").insert({
        ward_id: wardId,
        locality_name_en: nameEn.trim(),
        locality_name_te: nameTe.trim() || null,
        geography_source: "admin_manual_unconfirmed",
        is_authoritative: false,
      });
      if (error) throw new Error(error.message);
    },
    onSuccess: () => {
      setNameEn("");
      setNameTe("");
      setErrMsg(null);
      void qc.invalidateQueries({ queryKey: ["localities"] });
    },
    onError: (err) => setErrMsg(err instanceof Error ? err.message : "Failed to add locality."),
  });

  return (
    <div className="space-y-5">
      <div>
        <h1 className="text-xl font-semibold text-slate-900">Locality Management</h1>
        <p className="text-xs text-slate-500">Ward-linked localities and administrative sub-zones.</p>
      </div>

      {errMsg && <Alert variant="error">{errMsg}</Alert>}

      <Card>
        <CardHeader>
          <CardTitle>Add Locality Record</CardTitle>
        </CardHeader>
        <CardContent className="grid gap-3 md:grid-cols-4">
          <Select aria-label="Parent ward" value={wardId} onChange={(e) => setWardId(e.target.value)}>
            <option value="">Select ward...</option>
            {(wardsQuery.data ?? []).map((w) => (
              <option key={w.id} value={w.id}>
                {w.ward_code} — {w.ward_name_en}
              </option>
            ))}
          </Select>
          <Input placeholder="Locality Name (English)" value={nameEn} onChange={(e) => setNameEn(e.target.value)} />
          <Input placeholder="Locality Name (Telugu optional)" value={nameTe} onChange={(e) => setNameTe(e.target.value)} />
          <Button disabled={!wardId || !nameEn.trim() || addLocalityMutation.isPending} onClick={() => addLocalityMutation.mutate()}>
            Save Locality
          </Button>
        </CardContent>
      </Card>

      <Card>
        <CardContent>
          <DataState isLoading={localitiesQuery.isLoading} error={localitiesQuery.error} isEmpty={(localitiesQuery.data?.length ?? 0) === 0} emptyTitle="No localities added yet">
            <table className="w-full text-left text-xs">
              <thead className="border-b border-slate-200 text-slate-500">
                <tr>
                  <th className="py-2 pr-3">Locality Name</th>
                  <th className="py-2 pr-3">Telugu</th>
                  <th className="py-2 pr-3">Source</th>
                  <th className="py-2">Verified</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100">
                {(localitiesQuery.data ?? []).map((loc) => (
                  <tr key={loc.id}>
                    <td className="py-2 pr-3 font-medium">{loc.locality_name_en}</td>
                    <td className="py-2 pr-3">{loc.locality_name_te ?? "—"}</td>
                    <td className="py-2 pr-3">{loc.geography_source}</td>
                    <td className="py-2">
                      <Badge>{loc.is_authoritative ? "Authoritative" : "Unconfirmed"}</Badge>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </DataState>
        </CardContent>
      </Card>
    </div>
  );
}
