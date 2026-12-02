import React from "react";
import { describe, expect, it, vi, beforeEach } from "vitest";
import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import { AdminShell } from "@/components/layout/AdminShell";
import { PrivateMediaImage } from "@/components/ui/PrivateMediaImage";
import { GisControlRoomPage } from "@/modules/gis/GisControlRoomPage";
import { WardsManagementPage } from "@/modules/geography/GeographyPages";

const mockAuthState = {
  status: "authenticated" as const,
  session: null,
  userId: "user-wo",
  email: "wo@kmc.local",
  fullName: "Ward Officer",
  accountStatus: "active" as const,
  roles: [{ role: "ward_officer" as const, ward_id: "ward-1", team_id: null }] as Array<{
    role:
      | "super_admin"
      | "commissioner"
      | "sanitation_officer"
      | "ward_officer"
      | "supervisor"
      | "sanitation_worker"
      | "citizen";
    ward_id: string | null;
    team_id: string | null;
  }>,
  primaryRole: "ward_officer" as const,
  wardIds: ["ward-1"],
  isCitywide: false,
  errorMessage: null,
  refreshAuth: vi.fn(),
  signOut: vi.fn(),
};

vi.mock("@/modules/auth/AuthContext", () => ({
  useAdminAuth: () => mockAuthState,
}));

const mockInvoke = vi.fn();
const mockRpc = vi.fn();
const mockFrom = vi.fn();
const mockStorageDownload = vi.fn();

vi.mock("@/lib/supabase", () => ({
  invokeEdgeFunction: (...args: unknown[]) => mockInvoke(...args),
  getSupabaseClient: () => ({
    rpc: (...args: unknown[]) => mockRpc(...args),
    from: (...args: unknown[]) => mockFrom(...args),
    storage: {
      from: () => ({
        download: (...args: unknown[]) => mockStorageDownload(...args),
      }),
    },
    auth: { mfa: { listFactors: vi.fn(), enroll: vi.fn() } },
  }),
}));

function renderRoute(ui: React.ReactElement) {
  const qc = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(
    <QueryClientProvider client={qc}>
      <MemoryRouter initialEntries={["/"]}>
        <Routes>
          <Route path="/" element={ui}>
            <Route index element={<div>Home Child</div>} />
          </Route>
          <Route path="/wards" element={<div>Wards Governance Route</div>} />
          <Route path="/gis" element={<div>GIS Route</div>} />
        </Routes>
      </MemoryRouter>
    </QueryClientProvider>
  );
}

describe("AdminShell, GIS Control Room & 66-Ward Governance", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mockAuthState.roles = [{ role: "ward_officer", ward_id: "ward-1", team_id: null }];
    mockAuthState.primaryRole = "ward_officer";
    mockAuthState.isCitywide = false;
  });

  it("restricts system governance & staff provisioning nav links for ward_officer and keeps desktop sidebar sticky", () => {
    const { container } = renderRoute(<AdminShell />);
    expect(screen.getByText("GIS Control Room")).toBeInTheDocument();
    expect(screen.getByText("Complaints")).toBeInTheDocument();
    expect(screen.queryByText("Staff Provisioning")).not.toBeInTheDocument();
    expect(screen.queryByText("Configuration")).not.toBeInTheDocument();
    const aside = container.querySelector("aside");
    expect(aside?.className).toContain("lg:sticky");
    expect(aside?.className).toContain("lg:h-screen");
  });

  it("renders GIS Control Room filters, unconfirmed warning, and missing geometry stats", async () => {
    mockFrom.mockReturnValue({
      select: () => ({
        order: async () => ({ data: [], error: null }),
      }),
    });
    mockRpc.mockImplementation(async (fn: string) => {
      if (fn === "get_gis_ward_geojson") {
        return {
          data: [
            {
              ward_id: "w-1",
              ward_code: "KMC_W01",
              ward_number: 1,
              ward_name_en: "Ward 1 (Delimitation Register — Official Name Pending)",
              boundary_status: "unconfirmed",
              verification_status: "researching",
              is_authoritative: false,
              geography_source: "APSEC 2026 Vital Statistics (66 Wards)",
              missing_geometry: true,
              boundary_geojson: null,
              centroid_lat: null,
              centroid_lng: null,
            },
          ],
          error: null,
        };
      }
      return { data: [], error: null };
    });

    const qc = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(
      <QueryClientProvider client={qc}>
        <MemoryRouter>
          <GisControlRoomPage />
        </MemoryRouter>
      </QueryClientProvider>
    );

    await waitFor(() => {
      expect(screen.getByText(/Unconfirmed Ward Geography Active/i)).toBeInTheDocument();
    });
    expect(screen.getByText(/Mapped Polygons: 0\/1/i)).toBeInTheDocument();
    expect(screen.getByLabelText("Filter by status")).toBeInTheDocument();
    expect(screen.getByLabelText("Filter by priority")).toBeInTheDocument();
  });

  it("validates GeoJSON extent client-side and gates official approval to Commissioner role", async () => {
    const user = userEvent.setup();
    mockAuthState.roles = [{ role: "commissioner", ward_id: null, team_id: null }];
    mockAuthState.isCitywide = true;

    const sampleWard = {
      id: "11111111-1111-4111-8111-111111111111",
      ward_code: "KMC_W01",
      ward_number: 1,
      ward_name_en: "Ward 1 (Pending Gazette)",
      ward_name_te: null,
      official_name: null,
      zone_name: "Zone Pending",
      description: "Pending AP Gazette 21 Oct 2026 extraction",
      north_boundary: "unknown",
      south_boundary: "unknown",
      east_boundary: "unknown",
      west_boundary: "unknown",
      delimitation_version: "2026-66-wards",
      geography_source: "APSEC 2026",
      source_id: null,
      boundary_status: "unconfirmed",
      verification_status: "researching",
      is_authoritative: false,
      is_active: true,
      active_boundary_version_id: null,
      version: 1,
      updated_at: "2026-12-01T10:00:00Z",
    };

    const sampleVersion = {
      id: "22222222-2222-4222-8222-222222222222",
      ward_id: sampleWard.id,
      version_number: 1,
      geography_source: "Manual QGIS draft",
      boundary_status: "pending_verification",
      verification_status: "needs_review",
      is_authoritative: false,
      source_type: "manual_digitization",
      source_document: "Draft Trace v1",
      source_url: null,
      source_date: "2026-10-21",
      digitization_method: "qgis_manual",
      positional_accuracy_m: 15,
      confidence_level: "low",
      validation_report: { area_m2: 450000, overlap_warnings: [] },
      created_at: "2026-12-01T10:00:00Z",
      reviewed_at: null,
      approved_at: null,
    };

    mockFrom.mockImplementation((table: string) => {
      if (table === "wards") {
        return {
          select: () => ({
            order: () => ({
              order: async () => ({ data: [sampleWard], error: null }),
            }),
          }),
        };
      }
      if (table === "ward_boundary_versions") {
        return {
          select: () => ({
            order: () => ({
              limit: () => ({
                eq: async () => ({ data: [sampleVersion], error: null }),
              }),
            }),
          }),
        };
      }
      if (table === "geography_approvals") {
        return {
          select: () => ({
            eq: () => ({
              order: () => ({
                limit: async () => ({ data: [], error: null }),
              }),
            }),
          }),
        };
      }
      return {
        select: () => ({
          order: async () => ({ data: [], error: null }),
        }),
      };
    });

    mockRpc.mockImplementation(async (fn: string) => {
      if (fn === "get_gis_ward_geojson") {
        return {
          data: [
            {
              ward_id: sampleWard.id,
              ward_code: "KMC_W01",
              ward_number: 1,
              ward_name_en: sampleWard.ward_name_en,
              boundary_status: "unconfirmed",
              verification_status: "researching",
              is_authoritative: false,
              geography_source: "APSEC 2026",
              missing_geometry: true,
              boundary_geojson: null,
              centroid_lat: null,
              centroid_lng: null,
            },
          ],
          error: null,
        };
      }
      return { data: { verification_status: "draft" }, error: null };
    });

    const qc = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(
      <QueryClientProvider client={qc}>
        <MemoryRouter>
          <WardsManagementPage />
        </MemoryRouter>
      </QueryClientProvider>
    );

    await waitFor(() => {
      expect(screen.getByText("KMC_W01")).toBeInTheDocument();
    });
    expect(screen.getByText("Approve Officially")).toBeInTheDocument();

    const geoInput = screen.getByLabelText("GeoJSON polygon payload");
    await user.click(geoInput);
    await user.paste(
      '{"type":"Polygon","coordinates":[[[78.4,17.3],[78.5,17.3],[78.5,17.4],[78.4,17.4],[78.4,17.3]]]}'
    );

    await waitFor(() => {
      expect(
        screen.getByText(/Pre-flight Geometry Validation Failed/i)
      ).toBeInTheDocument();
    });
    expect(screen.getByRole("button", { name: "Save as Draft" })).toBeDisabled();

    await user.clear(geoInput);
    await user.paste(
      '{"type":"Polygon","coordinates":[[[82.23,16.95],[82.24,16.95],[82.24,16.96],[82.23,16.96],[82.23,16.95]]]}'
    );
    await waitFor(() => {
      expect(
        screen.getByText(/Pre-flight Geometry Validation Passed/i)
      ).toBeInTheDocument();
    });
    expect(screen.getByRole("button", { name: "Save as Draft" })).toBeEnabled();
  });

  it("keeps ward_officer read-only for polygon upload and official boundary approval", async () => {
    const sampleWard = {
      id: "11111111-1111-4111-8111-111111111111",
      ward_code: "KMC_W02",
      ward_number: 2,
      ward_name_en: "Ward 2 (Pending Gazette)",
      ward_name_te: null,
      official_name: null,
      zone_name: null,
      description: "Pending",
      north_boundary: "unknown",
      south_boundary: "unknown",
      east_boundary: "unknown",
      west_boundary: "unknown",
      delimitation_version: "2026-66-wards",
      geography_source: "APSEC 2026",
      source_id: null,
      boundary_status: "unconfirmed",
      verification_status: "researching",
      is_authoritative: false,
      is_active: true,
      active_boundary_version_id: null,
      version: 1,
      updated_at: "2026-12-01T10:00:00Z",
    };

    mockFrom.mockImplementation((table: string) => {
      if (table === "wards") {
        return {
          select: () => ({
            order: () => ({
              order: async () => ({ data: [sampleWard], error: null }),
            }),
          }),
        };
      }
      if (table === "ward_boundary_versions") {
        return {
          select: () => ({
            order: () => ({
              limit: () => ({
                eq: async () => ({ data: [], error: null }),
              }),
            }),
          }),
        };
      }
      if (table === "geography_approvals") {
        return {
          select: () => ({
            eq: () => ({
              order: () => ({
                limit: async () => ({ data: [], error: null }),
              }),
            }),
          }),
        };
      }
      return {
        select: () => ({
          order: async () => ({ data: [], error: null }),
        }),
      };
    });
    mockRpc.mockResolvedValue({ data: [], error: null });

    const qc = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(
      <QueryClientProvider client={qc}>
        <MemoryRouter>
          <WardsManagementPage />
        </MemoryRouter>
      </QueryClientProvider>
    );

    await waitFor(() => {
      expect(screen.getByText("KMC_W02")).toBeInTheDocument();
    });
    expect(screen.getByText(/read-only for ward boundary ingestion/i)).toBeInTheDocument();
    expect(screen.queryByText("Approve Officially")).not.toBeInTheDocument();
  });

  it("loads PrivateMediaImage via authenticated Storage download fallback and surfaces explicit errors", async () => {
    const user = userEvent.setup();
    const origCreateObjectUrl = URL.createObjectURL;
    const origRevokeObjectUrl = URL.revokeObjectURL;
    URL.createObjectURL = vi.fn(() => "blob:http://localhost/test-photo");
    URL.revokeObjectURL = vi.fn();

    try {
      mockInvoke.mockRejectedValueOnce(new Error("Sign unavailable"));
      mockStorageDownload.mockResolvedValueOnce({
        data: null,
        error: { message: "Object access denied" },
      });

      render(
        <PrivateMediaImage
          bucket="report-media-private"
          storagePath="u1/d1/photo.jpg"
          alt="Evidence preview"
          buttonLabel="Load Signed Image (Audited)"
        />
      );

      await user.click(screen.getByRole("button", { name: "Load Signed Image (Audited)" }));
      await waitFor(() => {
        expect(screen.getByText("Media Load Failed")).toBeInTheDocument();
      });
      expect(screen.getByText("Object access denied")).toBeInTheDocument();

      mockInvoke.mockRejectedValueOnce(new Error("Sign unavailable"));
      mockStorageDownload.mockResolvedValueOnce({
        data: new Blob(["img"], { type: "image/jpeg" }),
        error: null,
      });

      await user.click(screen.getByRole("button", { name: "Retry Loading Image" }));
      await waitFor(() => {
        expect(screen.getByAltText("Evidence preview")).toHaveAttribute(
          "src",
          "blob:http://localhost/test-photo"
        );
      });
    } finally {
      URL.createObjectURL = origCreateObjectUrl;
      URL.revokeObjectURL = origRevokeObjectUrl;
    }
  });
});
