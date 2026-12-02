import type { AppRole } from "@kmc/shared-types";

export interface EdgeFunctionContract {
  readonly name: string;
  readonly method: "POST";
  readonly authMode: "user_jwt" | "cron_secret";
  readonly allowedRoles?: readonly AppRole[];
}

export const EDGE_FUNCTIONS = {
  REGISTER_CITIZEN_PROFILE: {
    name: "register-citizen-profile",
    method: "POST",
    authMode: "user_jwt",
  },
  REQUEST_REPORT_UPLOAD_URL: {
    name: "request-report-upload-url",
    method: "POST",
    authMode: "user_jwt",
    allowedRoles: ["citizen"],
  },
  SUBMIT_CITIZEN_REPORT: {
    name: "submit-citizen-report",
    method: "POST",
    authMode: "user_jwt",
    allowedRoles: ["citizen"],
  },
  UPDATE_CITIZEN_REPORT_PIN: {
    name: "update-citizen-report-pin",
    method: "POST",
    authMode: "user_jwt",
    allowedRoles: ["citizen"],
  },
  REOPEN_CITIZEN_REPORT: {
    name: "reopen-citizen-report",
    method: "POST",
    authMode: "user_jwt",
    allowedRoles: ["citizen", "ward_officer", "sanitation_officer", "commissioner", "super_admin"],
  },
  PROVISION_STAFF_INVITE: {
    name: "provision-staff-invite",
    method: "POST",
    authMode: "user_jwt",
    allowedRoles: ["super_admin", "commissioner", "sanitation_officer"],
  },
  ACCEPT_STAFF_INVITE: {
    name: "accept-staff-invite",
    method: "POST",
    authMode: "user_jwt",
  },
  MANAGE_STAFF_INVITATION: {
    name: "manage-staff-invitation",
    method: "POST",
    authMode: "user_jwt",
    allowedRoles: ["super_admin", "commissioner", "sanitation_officer"],
  },
  MANAGE_USER_ACCOUNT: {
    name: "manage-user-account",
    method: "POST",
    authMode: "user_jwt",
    allowedRoles: ["super_admin", "commissioner", "sanitation_officer"],
  },
  TRANSITION_COMPLAINT: {
    name: "transition-complaint",
    method: "POST",
    authMode: "user_jwt",
    allowedRoles: [
      "super_admin",
      "commissioner",
      "sanitation_officer",
      "ward_officer",
      "supervisor",
    ],
  },
  ASSIGN_COMPLAINT: {
    name: "assign-complaint",
    method: "POST",
    authMode: "user_jwt",
    allowedRoles: [
      "super_admin",
      "commissioner",
      "sanitation_officer",
      "ward_officer",
      "supervisor",
    ],
  },
  REQUEST_EVIDENCE_UPLOAD_URL: {
    name: "request-evidence-upload-url",
    method: "POST",
    authMode: "user_jwt",
    allowedRoles: ["sanitation_worker", "supervisor"],
  },
  SYNC_STAFF_OPERATION: {
    name: "sync-staff-operation",
    method: "POST",
    authMode: "user_jwt",
    allowedRoles: ["sanitation_worker", "supervisor"],
  },
  GET_SIGNED_MEDIA_URL: {
    name: "get-signed-media-url",
    method: "POST",
    authMode: "user_jwt",
  },
  EXPORT_OPERATIONAL_REPORT: {
    name: "export-operational-report",
    method: "POST",
    authMode: "user_jwt",
    allowedRoles: ["super_admin", "commissioner", "sanitation_officer", "ward_officer"],
  },
  SUBMIT_DATA_SUBJECT_REQUEST: {
    name: "submit-data-subject-request",
    method: "POST",
    authMode: "user_jwt",
  },
  DISPATCH_NOTIFICATION_OUTBOX: {
    name: "dispatch-notification-outbox",
    method: "POST",
    authMode: "cron_secret",
  },
  RUN_SCHEDULED_MAINTENANCE: {
    name: "run-scheduled-maintenance",
    method: "POST",
    authMode: "cron_secret",
  },
} as const satisfies Record<string, EdgeFunctionContract>;

export const POSTGRES_RPCS = {
  CREATE_CITIZEN_REPORT: "create_citizen_report",
  UPDATE_CITIZEN_REPORT_LOCATION: "update_citizen_report_location",
  TRANSITION_WASTE_REPORT: "transition_waste_report",
  ASSIGN_WASTE_REPORT: "assign_waste_report",
  SYNC_STAFF_OPERATION_TX: "sync_staff_operation_tx",
  VERIFY_CLEANUP_SUBMISSION: "verify_cleanup_submission",
  GET_PUBLIC_NEARBY_APPROVED_REPORTS: "get_public_nearby_approved_reports",
  GET_WARD_COMPLAINT_SUMMARY: "get_ward_complaint_summary",
  GET_REPEAT_LOCATION_HOTSPOTS: "get_repeat_location_hotspots",
  GET_OPERATIONAL_KPIS: "get_operational_kpis",
} as const;
