import React, { useState } from "react";
import { NavLink, Outlet } from "react-router-dom";
import {
  Activity,
  AlertTriangle,
  BarChart3,
  Bell,
  Building2,
  CheckCircle2,
  ClipboardCheck,
  CopyCheck,
  Download,
  FileSearch,
  Layers,
  LayoutDashboard,
  LogOut,
  MapPin,
  Menu,
  RefreshCw,
  Settings,
  Shield,
  Users,
  UserCheck,
  Wrench,
  X,
} from "lucide-react";
import { useAdminAuth } from "@/modules/auth/AuthContext";
import { cn, ROLE_LABELS } from "@/lib/utils";
import { Badge, Button } from "@/components/ui/primitives";
import type { AppRole } from "@kmc/shared-types";

interface NavItem {
  to: string;
  label: string;
  icon: React.ComponentType<{ className?: string }>;
  roles?: readonly AppRole[];
}

interface NavGroup {
  title: string;
  items: NavItem[];
}

const NAV_GROUPS: NavGroup[] = [
  {
    title: "Operations",
    items: [
      { to: "/", label: "Overview", icon: LayoutDashboard },
      { to: "/gis", label: "GIS Control Room", icon: MapPin },
      { to: "/complaints", label: "Complaints", icon: FileSearch },
      {
        to: "/verification",
        label: "Complaint Verification",
        icon: CheckCircle2,
        roles: ["super_admin", "commissioner", "sanitation_officer", "ward_officer"],
      },
      {
        to: "/duplicates",
        label: "Duplicate Review",
        icon: CopyCheck,
        roles: ["super_admin", "commissioner", "sanitation_officer", "ward_officer"],
      },
      { to: "/assignments", label: "Assignments", icon: ClipboardCheck },
      { to: "/cleanup-verification", label: "Cleanup Verification", icon: Activity },
      { to: "/rework", label: "Rework Queue", icon: RefreshCw },
      { to: "/sla", label: "SLA & Escalations", icon: AlertTriangle },
    ],
  },
  {
    title: "Geography & Workforce",
    items: [
      { to: "/wards", label: "Wards & Boundaries", icon: Layers },
      { to: "/localities", label: "Localities", icon: Building2 },
      {
        to: "/staff",
        label: "Staff Provisioning",
        icon: UserCheck,
        roles: ["super_admin", "commissioner", "sanitation_officer"],
      },
      { to: "/teams", label: "Sanitation Teams", icon: Users },
    ],
  },
  {
    title: "Analytics & Audit",
    items: [
      { to: "/analytics", label: "Analytics", icon: BarChart3 },
      {
        to: "/exports",
        label: "Reports & Exports",
        icon: Download,
        roles: ["super_admin", "commissioner", "sanitation_officer", "ward_officer"],
      },
      { to: "/notifications", label: "Notifications", icon: Bell },
      {
        to: "/audit-logs",
        label: "Audit Logs",
        icon: FileSearch,
        roles: ["super_admin", "commissioner", "sanitation_officer"],
      },
    ],
  },
  {
    title: "System Governance",
    items: [
      {
        to: "/configuration",
        label: "Configuration",
        icon: Settings,
        roles: ["super_admin", "commissioner"],
      },
      {
        to: "/security",
        label: "Security Controls",
        icon: Shield,
        roles: ["super_admin", "commissioner", "sanitation_officer"],
      },
    ],
  },
];

export function AdminShell() {
  const auth = useAdminAuth();
  const [mobileOpen, setMobileOpen] = useState(false);

  const visibleGroups = NAV_GROUPS.map((group) => ({
    ...group,
    items: group.items.filter(
      (item) =>
        !item.roles || auth.roles.some((r) => item.roles?.includes(r.role))
    ),
  })).filter((g) => g.items.length > 0);

  const sidebarContent = (
    <div className="flex h-full flex-col border-r border-slate-200 bg-white">
      <div className="bg-[#0f2d52] px-4 py-4 text-white">
        <div className="flex items-center gap-2.5">
          <img
            src="/assets/branding/admin-portal-logo.png"
            alt="Klean Kakinada Admin Portal logo"
            className="h-11 w-11 shrink-0 rounded-lg border border-white/25 bg-white object-contain p-0.5"
          />
          <div className="min-w-0 flex-1">
            <p className="text-[10px] font-semibold uppercase tracking-widest text-amber-300">
              Kakinada Domain
            </p>
            <p className="truncate text-sm font-bold tracking-tight text-white">Klean Kakinada</p>
            <p className="truncate text-[11px] text-slate-200">Sanitation Operations Portal</p>
          </div>
        </div>
      </div>
      <div className="h-0.5 w-full bg-[#c26d10]" />

      <nav
        aria-label="Primary administration navigation"
        className="flex-1 space-y-5 overflow-y-auto px-2.5 py-4"
      >
        {visibleGroups.map((group) => (
          <div key={group.title}>
            <p className="mb-1.5 px-2.5 text-[10px] font-bold uppercase tracking-widest text-slate-500">
              {group.title}
            </p>
            <ul className="space-y-0.5">
              {group.items.map((item) => {
                const Icon = item.icon;
                return (
                  <li key={item.to}>
                    <NavLink
                      to={item.to}
                      end={item.to === "/"}
                      onClick={() => setMobileOpen(false)}
                      className={({ isActive }) =>
                        cn(
                          "flex items-center gap-2.5 rounded-[5px] border-l-[3px] px-2.5 py-2 text-[13px] transition-colors",
                          isActive
                            ? "border-l-[#0f2d52] bg-[#eef4fa] font-semibold text-[#0f2d52]"
                            : "border-l-transparent font-medium text-slate-700 hover:bg-slate-100 hover:text-slate-900"
                        )
                      }
                    >
                      <Icon className="h-4 w-4 shrink-0" />
                      <span>{item.label}</span>
                    </NavLink>
                  </li>
                );
              })}
            </ul>
          </div>
        ))}
      </nav>

      <div className="border-t border-slate-200 bg-slate-50/80 p-3">
        <div className="rounded-[5px] border border-slate-200 bg-white p-2.5">
          <p className="truncate text-xs font-semibold text-slate-900">{auth.fullName ?? auth.email}</p>
          <div className="mt-1.5 flex flex-wrap gap-1">
            {auth.primaryRole && (
              <Badge className="border-[#d5e2f1] bg-[#eef4fa] text-[#0f2d52]">
                {ROLE_LABELS[auth.primaryRole]}
              </Badge>
            )}
            <Badge>{auth.isCitywide ? "Citywide Scope" : `${auth.wardIds.length} Ward(s)`}</Badge>
          </div>
        </div>
        <Button
          variant="outline"
          size="sm"
          className="mt-2 w-full justify-center text-slate-700"
          onClick={() => void auth.signOut()}
        >
          <LogOut className="h-3.5 w-3.5" />
          Sign out
        </Button>
      </div>
    </div>
  );

  return (
    <div className="flex min-h-screen bg-[#f3f5f8] text-slate-900">
      {/* Desktop Sidebar */}
      <aside className="hidden w-64 shrink-0 lg:sticky lg:top-0 lg:block lg:h-screen lg:overflow-hidden">
        {sidebarContent}
      </aside>

      {/* Tablet / Mobile Drawer */}
      {mobileOpen && (
        <div className="fixed inset-0 z-50 flex lg:hidden">
          <div
            className="fixed inset-0 bg-slate-900/45"
            onClick={() => setMobileOpen(false)}
            aria-hidden="true"
          />
          <aside className="relative z-10 h-full w-64">{sidebarContent}</aside>
        </div>
      )}

      <div className="flex min-w-0 flex-1 flex-col">
        <div className="h-[3px] w-full bg-[#0f2d52]" />
        <header className="sticky top-0 z-30 border-b border-slate-200 bg-white">
          <div className="flex flex-wrap items-center justify-between gap-3 px-4 py-2.5 lg:px-6">
            <div className="flex min-w-0 items-center gap-3">
              <button
                type="button"
                aria-label="Open navigation menu"
                className="rounded-[5px] border border-slate-200 p-1.5 text-slate-700 hover:bg-slate-100 lg:hidden"
                onClick={() => setMobileOpen((o) => !o)}
              >
                {mobileOpen ? <X className="h-5 w-5" /> : <Menu className="h-5 w-5" />}
              </button>

              <div className="hidden items-center gap-2 sm:flex">
                <img
                  src="/assets/branding/ap-govt-logo.jpg"
                  alt="Government of Andhra Pradesh emblem"
                  className="h-8 w-8 rounded-full border border-slate-200 bg-white object-contain p-0.5"
                />
                <img
                  src="/assets/branding/kmc-logo.jpg"
                  alt="Kakinada Municipal Corporation crest"
                  className="h-8 w-8 rounded-full border border-slate-200 bg-white object-contain p-0.5"
                />
                <img
                  src="/assets/branding/kakinada-smart-city-logo.jpg"
                  alt="Kakinada Smart City logo"
                  className="h-8 w-11 rounded-[4px] border border-slate-200 bg-white object-contain p-0.5"
                />
              </div>

              <div className="min-w-0">
                <p className="truncate text-xs font-semibold text-[#0f2d52]">
                  Kakinada Municipal Corporation — Solid Waste &amp; Sanitation Directorate
                </p>
                <div className="flex items-center gap-1.5 text-[11px] text-slate-600">
                  <Wrench className="h-3 w-3 shrink-0 text-amber-600" />
                  <span className="truncate">
                    Engineering / Pilot Readiness Build — Ward geography marked{" "}
                    <strong>unconfirmed</strong> until official KMC GIS import is verified.
                  </span>
                </div>
              </div>
            </div>

            <div className="hidden items-center gap-2.5 md:flex">
              {auth.primaryRole && (
                <div className="text-right">
                  <p className="text-xs font-semibold text-slate-900">
                    {auth.fullName ?? auth.email}
                  </p>
                  <p className="text-[11px] text-slate-500">
                    {ROLE_LABELS[auth.primaryRole]} ·{" "}
                    {auth.isCitywide ? "Citywide" : `${auth.wardIds.length} Ward(s)`}
                  </p>
                </div>
              )}
              <Button variant="outline" size="sm" onClick={() => void auth.signOut()}>
                <LogOut className="h-3.5 w-3.5" />
                Sign out
              </Button>
            </div>
          </div>
        </header>

        <main className="flex-1 p-4 lg:p-6">
          <Outlet />
        </main>

        <footer className="border-t border-slate-200 bg-white px-4 py-2.5 text-[11px] text-slate-500 lg:px-6">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <span>
              KMC Clean City · Community Service Project (Pilot architecture; not an official KMC
              deployment without formal authorization)
            </span>
            <span>PostgreSQL + PostGIS Authoritative Source · All actions audited</span>
          </div>
        </footer>
      </div>
    </div>
  );
}
