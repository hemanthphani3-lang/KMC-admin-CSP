import React from "react";
import { describe, expect, it, vi, beforeEach } from "vitest";
import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { MemoryRouter } from "react-router-dom";
import { LoginPage } from "@/modules/auth/LoginPage";
import { OverviewPage } from "@/modules/overview/OverviewPage";
import { ComplaintVerificationPage } from "@/modules/complaints/ComplaintsPages";
import { AssignmentsPage, TeamsManagementPage } from "@/modules/workforce/WorkforcePages";

const mockAuthState = {
  status: "authenticated" as const,
  session: null,
  userId: "user-1",
  email: "officer@kmc.local",
  fullName: "Ward Officer 1",
  accountStatus: "active" as const,
  roles: [{ role: "ward_officer" as const, ward_id: "ward-1", team_id: null }],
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

vi.mock("@/lib/supabase", () => ({
  invokeEdgeFunction: (...args: unknown[]) => mockInvoke(...args),
  getSupabaseClient: () => ({
    rpc: (...args: unknown[]) => mockRpc(...args),
    from: (...args: unknown[]) => mockFrom(...args),
    auth: { mfa: { listFactors: vi.fn(), enroll: vi.fn() } },
  }),
}));

function renderWithQuery(ui: React.ReactElement) {
  const qc = new QueryClient({
    defaultOptions: { queries: { retry: false } },
  });
  return render(
    <QueryClientProvider client={qc}>
      <MemoryRouter>{ui}</MemoryRouter>
    </QueryClientProvider>
  );
}

describe("KMC Admin Web operational modules", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mockAuthState.status = "authenticated";
  });

  it("displays explicit access denied message when account is unauthorized", () => {
    (mockAuthState as unknown as { status: string }).status = "unauthorized";
    renderWithQuery(<LoginPage />);
    expect(screen.getByText(/Administrative Access Denied/i)).toBeInTheDocument();
  });

  it("surfaces backend error state on OverviewPage instead of fake fallback numbers", async () => {
    mockRpc.mockResolvedValue({ data: null, error: { message: "Database timeout" } });
    mockFrom.mockReturnValue({
      select: () => ({
        is: () => ({
          order: () => ({
            limit: async () => ({ data: [], error: null }),
          }),
        }),
      }),
    });

    renderWithQuery(<OverviewPage />);
    await waitFor(() => {
      expect(screen.getAllByText(/Database timeout/i).length).toBeGreaterThan(0);
    });
  });

  it("requires >=10 character rejection reason before enabling Reject action", async () => {
    const user = userEvent.setup();
    const reportRow = {
      id: "rep-1",
      tracking_number: "KMC-2026-100001",
      reporter_id: "cit-1",
      category_id: "cat-1",
      status: "under_review",
      priority: "high",
      description: "Overflowing bin",
      landmark_text: null,
      ward_id: "ward-1",
      locality_id: null,
      geography_confirmed: false,
      out_of_jurisdiction: false,
      location_accuracy_m: 12,
      location_source: "gps",
      canonical_report_id: null,
      active_assignment_id: null,
      reopen_count: 0,
      rework_count: 0,
      sla_due_at: null,
      submitted_at: "2026-12-01T10:00:00Z",
      verified_at: null,
      assigned_at: null,
      resolved_at: null,
      version: 2,
    };

    mockFrom.mockImplementation(() => ({
      select: () => ({
        is: () => ({
          order: () => ({
            limit: (n: number) => ({
              eq: (_col: string, val: string) =>
                Promise.resolve({
                  data: val === "under_review" && n === 200 ? [reportRow] : [],
                  error: null,
                }),
            }),
          }),
        }),
      }),
    }));

    renderWithQuery(<ComplaintVerificationPage />);
    const rejectBtn = await screen.findByRole("button", { name: "Reject" });
    expect(rejectBtn).toBeDisabled();

    const reasonInput = screen.getByLabelText(/Reason for KMC-2026-100001/i);
    await user.type(reasonInput, "Duplicate location invalid photo");
    expect(rejectBtn).toBeEnabled();

    mockInvoke.mockResolvedValue({ transition: { to_status: "verified" } });
    await user.click(screen.getByRole("button", { name: "Verify" }));
    expect(mockInvoke).toHaveBeenCalledWith("transition-complaint", {
      reportId: "rep-1",
      toStatus: "verified",
      expectedVersion: 2,
      reasonCode: "OFFICER_VERIFIED",
    });
  });

  it("reports partial bulk assignment failures cleanly", async () => {
    const user = userEvent.setup();
    const verifiedReports = [
      {
        id: "rep-a",
        tracking_number: "KMC-2026-100010",
        status: "verified",
        priority: "medium",
        version: 3,
      },
      {
        id: "rep-b",
        tracking_number: "KMC-2026-100011",
        status: "verified",
        priority: "medium",
        version: 3,
      },
    ];

    mockFrom.mockImplementation((table: string) => {
      if (table === "waste_reports") {
        return {
          select: () => ({
            is: () => ({
              order: () => ({
                limit: () => ({
                  eq: async () => ({ data: verifiedReports, error: null }),
                }),
              }),
            }),
          }),
        };
      }
      if (table === "user_roles") {
        return {
          select: () => ({
            eq: () => ({
              in: async () => ({ data: [], error: null }),
            }),
          }),
        };
      }
      return {
        select: () => ({
          order: async () => ({
            data: [{ id: "team-1", team_code: "W01-A", team_name: "Alpha" }],
            error: null,
          }),
        }),
      };
    });

    mockInvoke.mockResolvedValue({
      total: 2,
      succeeded: 1,
      failed: 1,
      results: [
        { reportId: "rep-a", ok: true },
        { reportId: "rep-b", ok: false, message: "FORBIDDEN_WARD_SCOPE" },
      ],
    });

    renderWithQuery(<AssignmentsPage />);
    await user.click(await screen.findByLabelText("Select KMC-2026-100010"));
    await user.click(screen.getByLabelText("Select KMC-2026-100011"));
    await user.selectOptions(screen.getByLabelText("Target sanitation team"), "team-1");
    await user.click(screen.getByRole("button", { name: /Assign 2 Selected/i }));

    await waitFor(() => {
      expect(screen.getByText(/Assigned 1 report\(s\); failed 1 report\(s\)/i)).toBeInTheDocument();
      expect(screen.getByText(/rep-b: FORBIDDEN_WARD_SCOPE/i)).toBeInTheDocument();
    });
  });

  it("allows adding and removing team members in TeamsManagementPage via manage_team_member RPC", async () => {
    const user = userEvent.setup();
    let roster: Array<Record<string, unknown>> = [];

    mockFrom.mockImplementation((table: string) => {
      if (table === "wards") {
        return {
          select: () => ({
            order: () => ({
              order: async () => ({
                data: [{ id: "ward-1", ward_code: "WARD-01", ward_name_en: "Ward 1" }],
                error: null,
              }),
            }),
          }),
        };
      }
      if (table === "sanitation_teams") {
        return {
          select: () => ({
            order: async () => ({
              data: [
                {
                  id: "team-1",
                  team_code: "W01-A",
                  team_name: "Alpha",
                  ward_id: "ward-1",
                  is_active: true,
                  wards: { ward_code: "WARD-01", ward_name_en: "Ward 1" },
                },
              ],
              error: null,
            }),
          }),
        };
      }
      if (table === "user_roles") {
        return {
          select: () => ({
            eq: () => ({
              in: async () => ({
                data: [
                  {
                    user_id: "staff-1",
                    role: "sanitation_worker",
                    ward_id: "ward-1",
                    team_id: null,
                    profiles: {
                      full_name: "Ravi Kumar",
                      email: "staff@gmail.com",
                      employee_id: "EMP-101",
                      account_status: "active",
                    },
                  },
                ],
                error: null,
              }),
            }),
          }),
        };
      }
      if (table === "team_members") {
        return {
          select: (columns: string) => {
            expect(columns).toContain("profiles!team_members_user_id_fkey(");
            return {
              eq: () => ({
                eq: () => ({
                  order: async () => ({ data: roster, error: null }),
                }),
              }),
            };
          },
        };
      }
      return { select: () => ({ order: async () => ({ data: [], error: null }) }) };
    });

    mockRpc.mockImplementation(async (fn: string, params: Record<string, unknown>) => {
      if (fn === "manage_team_member" && params.p_action === "add") {
        roster = [
          {
            id: "tm-1",
            team_id: "team-1",
            user_id: "staff-1",
            member_role: params.p_member_role,
            is_active: true,
            joined_at: "2026-12-02T05:00:00Z",
            profiles: {
              full_name: "Ravi Kumar",
              email: "staff@gmail.com",
              employee_id: "EMP-101",
            },
          },
        ];
        return { data: [{ membership_id: "tm-1" }], error: null };
      }
      if (fn === "manage_team_member" && params.p_action === "remove") {
        roster = [];
        return { data: [{ membership_id: "tm-1", membership_active: false }], error: null };
      }
      return { data: null, error: null };
    });

    renderWithQuery(<TeamsManagementPage />);

    const staffSelect = await screen.findByLabelText("Staff member");
    await waitFor(() => {
      expect(screen.getByRole("option", { name: /Ravi Kumar/i })).toBeInTheDocument();
    });

    await user.selectOptions(staffSelect, "staff-1");
    await user.selectOptions(screen.getByLabelText("Team member role"), "sanitation_worker");
    await user.click(screen.getByRole("button", { name: "Add Member" }));

    await waitFor(() => {
      expect(mockRpc).toHaveBeenCalledWith("manage_team_member", {
        p_team_id: "team-1",
        p_user_id: "staff-1",
        p_member_role: "sanitation_worker",
        p_action: "add",
      });
      expect(screen.getByText("Ravi Kumar")).toBeInTheDocument();
    });

    await user.click(screen.getByRole("button", { name: "Remove" }));
    await waitFor(() => {
      expect(mockRpc).toHaveBeenCalledWith("manage_team_member", {
        p_team_id: "team-1",
        p_user_id: "staff-1",
        p_member_role: "sanitation_worker",
        p_action: "remove",
      });
    });
  });
});
