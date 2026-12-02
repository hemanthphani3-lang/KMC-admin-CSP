import { clsx, type ClassValue } from "clsx";
import { twMerge } from "tailwind-merge";
import type { AppRole, ReportPriority, ReportStatus } from "@kmc/shared-types";

export function cn(...inputs: ClassValue[]) {
  return twMerge(clsx(inputs));
}

export function formatDateTime(iso: string | null | undefined): string {
  if (!iso) return "—";
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return "—";
  return new Intl.DateTimeFormat("en-IN", {
    dateStyle: "medium",
    timeStyle: "short",
  }).format(d);
}

export function formatMinutes(mins: number | null | undefined): string {
  if (mins === null || mins === undefined) return "—";
  if (mins < 60) return `${Math.round(mins)} min`;
  const hrs = mins / 60;
  if (hrs < 24) return `${hrs.toFixed(1)} hr`;
  return `${(hrs / 24).toFixed(1)} d`;
}

export function formatPercentRate(rate: number | null | undefined): string {
  if (rate === null || rate === undefined) return "—";
  return `${(rate * 100).toFixed(1)}%`;
}

export const ROLE_LABELS: Record<AppRole, string> = {
  super_admin: "Super Administrator",
  commissioner: "Municipal Commissioner",
  sanitation_officer: "Sanitation Officer",
  ward_officer: "Ward Officer",
  supervisor: "Field Supervisor",
  sanitation_worker: "Sanitation Worker",
  citizen: "Citizen",
};

export const STATUS_LABELS: Record<ReportStatus, string> = {
  submitted: "Submitted",
  under_review: "Under Review",
  verified: "Verified",
  rejected: "Rejected",
  duplicate: "Duplicate",
  assigned: "Assigned",
  in_progress: "In Progress",
  cleanup_submitted: "Cleanup Submitted",
  awaiting_verification: "Awaiting Verification",
  rework_required: "Rework Required",
  resolved: "Resolved",
  reopened: "Reopened",
};

export const STATUS_BADGE_CLASSES: Record<ReportStatus, string> = {
  submitted: "bg-slate-100 text-slate-800 border-slate-200",
  under_review: "bg-sky-50 text-sky-800 border-sky-200",
  verified: "bg-teal-50 text-teal-800 border-teal-200",
  rejected: "bg-rose-50 text-rose-800 border-rose-200",
  duplicate: "bg-zinc-100 text-zinc-700 border-zinc-200",
  assigned: "bg-indigo-50 text-indigo-800 border-indigo-200",
  in_progress: "bg-amber-50 text-amber-800 border-amber-200",
  cleanup_submitted: "bg-cyan-50 text-cyan-800 border-cyan-200",
  awaiting_verification: "bg-violet-50 text-violet-800 border-violet-200",
  rework_required: "bg-orange-50 text-orange-800 border-orange-200",
  resolved: "bg-emerald-50 text-emerald-800 border-emerald-200",
  reopened: "bg-red-50 text-red-800 border-red-200",
};

export const PRIORITY_BADGE_CLASSES: Record<ReportPriority, string> = {
  low: "bg-slate-100 text-slate-700 border-slate-200",
  medium: "bg-sky-50 text-sky-700 border-sky-200",
  high: "bg-amber-50 text-amber-800 border-amber-200",
  critical: "bg-rose-50 text-rose-800 border-rose-200",
};
