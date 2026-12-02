import { beforeEach, describe, expect, it, vi } from "vitest";

const mockRpc = vi.fn();
const mockFrom = vi.fn();
const mockCreateSignedUrl = vi.fn();
const mockDownload = vi.fn();
const mockGetSession = vi.fn();

vi.mock("@/lib/env", () => ({
  getAdminEnv: () => ({
    supabaseUrl: "https://example.supabase.co",
    supabasePublishableKey: "sb_publishable_test_key_value",
    environment: "test",
    isConfigured: true,
  }),
}));

vi.mock("@supabase/supabase-js", () => ({
  createClient: () => ({
    rpc: (...args: unknown[]) => mockRpc(...args),
    from: (...args: unknown[]) => mockFrom(...args),
    storage: {
      from: () => ({
        createSignedUrl: (...args: unknown[]) => mockCreateSignedUrl(...args),
        download: (...args: unknown[]) => mockDownload(...args),
      }),
    },
    auth: {
      getSession: () => mockGetSession(),
    },
  }),
}));

import { invokeEdgeFunction, recordsToCsv, EdgeApiError } from "@/lib/supabase";

describe("invokeEdgeFunction CORS/404 fallback handling", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mockGetSession.mockResolvedValue({ data: { session: { access_token: "jwt-123" } } });
  });

  it("falls back to transition_waste_report RPC when fetch throws TypeError ('Failed to fetch')", async () => {
    vi.stubGlobal("fetch", vi.fn().mockRejectedValue(new TypeError("Failed to fetch")));
    mockRpc.mockResolvedValue({
      data: [{ report_id: "rep-1", from_status: "submitted", to_status: "under_review", new_version: 2 }],
      error: null,
    });

    const result = await invokeEdgeFunction<{ transition: { to_status: string } }>(
      "transition-complaint",
      { reportId: "rep-1", toStatus: "under_review", expectedVersion: 1 }
    );

    expect(mockRpc).toHaveBeenCalledWith("transition_waste_report", {
      p_report_id: "rep-1",
      p_to_status: "under_review",
      p_expected_version: 1,
      p_reason_code: null,
      p_reason_text: null,
      p_canonical_report_id: null,
      p_priority: null,
    });
    expect(result.transition.to_status).toBe("under_review");
  });

  it("falls back to direct PostgREST export when export-operational-report hits CORS/404", async () => {
    vi.stubGlobal("fetch", vi.fn().mockRejectedValue(new TypeError("Failed to fetch")));
    const rows = [
      { id: "r1", tracking_number: "KMC-2026-100001", status: "submitted", landmark_text: 'Near "Gate 1"' },
    ];
    mockFrom.mockReturnValue({
      select: () => ({
        is: () => ({
          order: () => ({
            limit: async () => ({ data: rows, error: null }),
          }),
        }),
      }),
    });

    const res = await invokeEdgeFunction<{ count: number; records: Array<Record<string, unknown>> }>(
      "export-operational-report",
      { format: "json", purposeReason: "Review" }
    );

    expect(res.count).toBe(1);
    const csv = recordsToCsv(res.records);
    expect(csv).toContain("tracking_number");
    expect(csv).toContain('"Near ""Gate 1"""');
  });

  it("raises a descriptive EdgeApiError instead of generic 'Failed to fetch' for Edge-only functions", async () => {
    vi.stubGlobal("fetch", vi.fn().mockRejectedValue(new TypeError("Failed to fetch")));

    await expect(
      invokeEdgeFunction("provision-staff-invite", { email: "new@kmc.gov.in" })
    ).rejects.toSatisfy(
      (err: unknown) =>
        err instanceof EdgeApiError &&
        err.status === 503 &&
        err.message.includes("Edge Function 'provision-staff-invite' is not deployed or could not be reached")
    );
  });
});
