export const APP_ROLES = [
  "super_admin",
  "commissioner",
  "sanitation_officer",
  "ward_officer",
  "supervisor",
  "sanitation_worker",
  "citizen",
] as const;

export type AppRole = (typeof APP_ROLES)[number];

export const STAFF_AND_ADMIN_ROLES: readonly AppRole[] = [
  "super_admin",
  "commissioner",
  "sanitation_officer",
  "ward_officer",
  "supervisor",
  "sanitation_worker",
] as const;

export const ADMIN_PORTAL_ROLES: readonly AppRole[] = [
  "super_admin",
  "commissioner",
  "sanitation_officer",
  "ward_officer",
  "supervisor",
] as const;

export const CITYWIDE_OPS_ROLES: readonly AppRole[] = [
  "super_admin",
  "commissioner",
  "sanitation_officer",
] as const;

export const ACCOUNT_STATUSES = [
  "pending_verification",
  "active",
  "suspended",
  "deactivated",
  "deletion_requested",
  "anonymized",
] as const;

export type AccountStatus = (typeof ACCOUNT_STATUSES)[number];

export const LOCALES = ["en", "te"] as const;
export type SupportedLocale = (typeof LOCALES)[number];

export function isAdminPortalRole(role: AppRole): boolean {
  return ADMIN_PORTAL_ROLES.includes(role);
}

export function isCitywideOpsRole(role: AppRole): boolean {
  return CITYWIDE_OPS_ROLES.includes(role);
}
