import React from "react";
import { BrowserRouter, Navigate, Route, Routes } from "react-router-dom";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import type { AppRole } from "@kmc/shared-types";
import { AuthProvider, useAdminAuth } from "@/modules/auth/AuthContext";
import { LoginPage } from "@/modules/auth/LoginPage";
import { AdminShell } from "@/components/layout/AdminShell";
import { OverviewPage } from "@/modules/overview/OverviewPage";
import { GisControlRoomPage } from "@/modules/gis/GisControlRoomPage";
import {
  ComplaintsPage,
  ComplaintVerificationPage,
  DuplicateReviewPage,
} from "@/modules/complaints/ComplaintsPages";
import {
  AssignmentsPage,
  StaffManagementPage,
  TeamsManagementPage,
} from "@/modules/workforce/WorkforcePages";
import {
  CleanupVerificationPage,
  ReworkManagementPage,
  SlaEscalationsPage,
} from "@/modules/verification/CleanupAndReworkPages";
import {
  LocalitiesManagementPage,
  WardsManagementPage,
} from "@/modules/geography/GeographyPages";
import {
  AnalyticsPage,
  ReportsExportsPage,
} from "@/modules/analytics/AnalyticsAndExportsPages";
import {
  AuditLogsPage,
  ConfigurationPage,
  NotificationsPage,
  SecurityControlsPage,
} from "@/modules/governance/GovernancePages";
import { Alert } from "@/components/ui/primitives";

const queryClient = new QueryClient({
  defaultOptions: {
    queries: {
      staleTime: 30_000,
      retry: 1,
    },
  },
});

function RoleGate({
  allowed,
  children,
}: {
  allowed?: readonly AppRole[];
  children: React.ReactNode;
}) {
  const auth = useAdminAuth();
  if (!allowed || auth.roles.some((r) => allowed.includes(r.role))) {
    return <>{children}</>;
  }
  return (
    <Alert variant="error" title="Insufficient Role Scope">
      Your assigned municipal role does not permit viewing or operating this module.
    </Alert>
  );
}

function AdminRoutes() {
  const auth = useAdminAuth();

  if (auth.status === "loading") {
    return (
      <div className="flex min-h-screen items-center justify-center bg-slate-50 text-sm text-slate-600">
        Verifying municipal authorization...
      </div>
    );
  }

  if (auth.status !== "authenticated") {
    return <LoginPage />;
  }

  return (
    <Routes>
      <Route element={<AdminShell />}>
        <Route index element={<OverviewPage />} />
        <Route path="/gis" element={<GisControlRoomPage />} />
        <Route path="/complaints" element={<ComplaintsPage />} />
        <Route
          path="/verification"
          element={
            <RoleGate allowed={["super_admin", "commissioner", "sanitation_officer", "ward_officer"]}>
              <ComplaintVerificationPage />
            </RoleGate>
          }
        />
        <Route
          path="/duplicates"
          element={
            <RoleGate allowed={["super_admin", "commissioner", "sanitation_officer", "ward_officer"]}>
              <DuplicateReviewPage />
            </RoleGate>
          }
        />
        <Route path="/assignments" element={<AssignmentsPage />} />
        <Route path="/cleanup-verification" element={<CleanupVerificationPage />} />
        <Route path="/rework" element={<ReworkManagementPage />} />
        <Route path="/sla" element={<SlaEscalationsPage />} />
        <Route path="/wards" element={<WardsManagementPage />} />
        <Route path="/localities" element={<LocalitiesManagementPage />} />
        <Route
          path="/staff"
          element={
            <RoleGate allowed={["super_admin", "commissioner", "sanitation_officer"]}>
              <StaffManagementPage />
            </RoleGate>
          }
        />
        <Route path="/teams" element={<TeamsManagementPage />} />
        <Route path="/analytics" element={<AnalyticsPage />} />
        <Route
          path="/exports"
          element={
            <RoleGate allowed={["super_admin", "commissioner", "sanitation_officer", "ward_officer"]}>
              <ReportsExportsPage />
            </RoleGate>
          }
        />
        <Route path="/notifications" element={<NotificationsPage />} />
        <Route
          path="/audit-logs"
          element={
            <RoleGate allowed={["super_admin", "commissioner", "sanitation_officer"]}>
              <AuditLogsPage />
            </RoleGate>
          }
        />
        <Route
          path="/configuration"
          element={
            <RoleGate allowed={["super_admin", "commissioner"]}>
              <ConfigurationPage />
            </RoleGate>
          }
        />
        <Route
          path="/security"
          element={
            <RoleGate allowed={["super_admin", "commissioner", "sanitation_officer"]}>
              <SecurityControlsPage />
            </RoleGate>
          }
        />
        <Route path="*" element={<Navigate to="/" replace />} />
      </Route>
    </Routes>
  );
}

export function App() {
  return (
    <QueryClientProvider client={queryClient}>
      <AuthProvider>
        <BrowserRouter>
          <AdminRoutes />
        </BrowserRouter>
      </AuthProvider>
    </QueryClientProvider>
  );
}
