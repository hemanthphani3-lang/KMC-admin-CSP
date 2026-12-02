-- Phase 2/8 Fix Migration 0012: Explicit Schema, Table, and Sequence Grants for Supabase Roles
-- Root-cause fix: PostgREST enforces PostgreSQL table GRANTs prior to evaluating RLS policies.
-- Without explicit GRANTs for `authenticated`, Supabase projects with hardened default privileges
-- fail with SQLSTATE 42501 ("permission denied for table profiles / user_roles").

SET search_path = public, extensions, pg_temp;

GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
GRANT USAGE ON SCHEMA private TO authenticated, service_role;

-- Service role (Edge Functions & backend workers only)
GRANT ALL PRIVILEGES ON ALL TABLES IN SCHEMA public TO service_role;
GRANT ALL PRIVILEGES ON ALL SEQUENCES IN SCHEMA public TO service_role;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO service_role;

-- Authenticated sequence usage
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO authenticated;

-- Least-privilege table grants matching 202612010008 + 202612020011 RLS policies
GRANT SELECT, UPDATE ON public.profiles TO authenticated;
GRANT SELECT ON public.user_roles TO authenticated;
GRANT SELECT ON public.staff_invitations TO authenticated;

GRANT SELECT, INSERT, UPDATE, DELETE ON
  public.wards,
  public.ward_boundary_versions,
  public.localities,
  public.waste_categories,
  public.service_targets,
  public.sanitation_teams,
  public.notification_devices,
  public.consent_records
TO authenticated;

GRANT SELECT, INSERT ON public.data_subject_requests TO authenticated;
GRANT SELECT, UPDATE ON public.notifications TO authenticated;

GRANT SELECT ON
  public.waste_reports,
  public.report_media,
  public.report_location_history,
  public.report_status_history,
  public.report_events,
  public.report_duplicates,
  public.team_members,
  public.assignments,
  public.assignment_history,
  public.task_checklists,
  public.task_evidence,
  public.cleanup_verifications,
  public.notification_outbox,
  public.notification_deliveries,
  public.audit_logs,
  public.data_access_logs,
  public.system_incidents,
  public.job_execution_logs,
  public.report_sla_events,
  public.configuration_history,
  public.device_registrations,
  public.sync_operations,
  public.daily_analytics_snapshots
TO authenticated;
