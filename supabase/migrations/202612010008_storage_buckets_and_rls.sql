-- Phase 1 Migration 0008: Private Storage Buckets, Strict RLS Policies Across All Tables

SET search_path = public, extensions, pg_temp;

-- Create Private Storage Buckets (never public)
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES
  ('report-media-private', 'report-media-private', false, 5242880, ARRAY['image/jpeg', 'image/png', 'image/webp']),
  ('task-evidence-private', 'task-evidence-private', false, 5242880, ARRAY['image/jpeg', 'image/png', 'image/webp'])
ON CONFLICT (id) DO UPDATE
  SET public = false,
      file_size_limit = EXCLUDED.file_size_limit,
      allowed_mime_types = EXCLUDED.allowed_mime_types;

-- Storage Object Policies (Private Buckets)
CREATE POLICY "Citizens upload own report media"
  ON storage.objects FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'report-media-private'
    AND private.has_any_role(ARRAY['citizen']::public.app_role[])
    AND (storage.foldername(name))[1] = auth.uid()::text
  );

CREATE POLICY "Authorized users read report media"
  ON storage.objects FOR SELECT TO authenticated
  USING (
    bucket_id = 'report-media-private'
    AND (
      (storage.foldername(name))[1] = auth.uid()::text
      OR private.has_citywide_ops_role()
      OR EXISTS (
        SELECT 1 FROM public.report_media rm
        JOIN public.waste_reports wr ON wr.id = rm.report_id
        WHERE rm.storage_path = name
          AND (private.can_access_ward(wr.ward_id) OR private.is_assigned_worker_for_report(wr.id))
      )
    )
  );

CREATE POLICY "Staff upload own assignment evidence"
  ON storage.objects FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'task-evidence-private'
    AND private.has_any_role(ARRAY['sanitation_worker', 'supervisor']::public.app_role[])
    AND (storage.foldername(name))[1] = auth.uid()::text
  );

CREATE POLICY "Authorized users read task evidence"
  ON storage.objects FOR SELECT TO authenticated
  USING (
    bucket_id = 'task-evidence-private'
    AND (
      (storage.foldername(name))[1] = auth.uid()::text
      OR private.has_citywide_ops_role()
      OR EXISTS (
        SELECT 1 FROM public.task_evidence te
        JOIN public.waste_reports wr ON wr.id = te.report_id
        WHERE te.storage_path = name
          AND (private.can_access_ward(wr.ward_id) OR private.is_assigned_worker_for_report(wr.id))
      )
    )
  );

-- Enable RLS on ALL domain tables
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_roles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.staff_invitations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.wards ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ward_boundary_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.localities ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.waste_categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.service_targets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.waste_reports ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.report_media ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.report_location_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.report_status_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.report_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.report_duplicates ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sanitation_teams ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.team_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.assignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.assignment_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.task_checklists ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.task_evidence ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.cleanup_verifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notification_devices ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notification_outbox ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notification_deliveries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.audit_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.data_access_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.consent_records ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.data_subject_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.system_incidents ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.job_execution_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.report_sla_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.configuration_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_registrations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sync_operations ENABLE ROW LEVEL SECURITY;

-- 1. Profiles: self read, ops read; no client privilege/status escalation
CREATE POLICY "profiles_select_self_or_ops"
  ON public.profiles FOR SELECT TO authenticated
  USING (
    id = auth.uid()
    OR private.has_citywide_ops_role()
    OR private.has_any_role(ARRAY['ward_officer', 'supervisor']::public.app_role[])
  );

CREATE POLICY "profiles_update_self_safe_fields"
  ON public.profiles FOR UPDATE TO authenticated
  USING (id = auth.uid() AND account_status = 'active')
  WITH CHECK (
    id = auth.uid()
    AND account_status = 'active'
    AND employee_id IS NOT DISTINCT FROM (SELECT p.employee_id FROM public.profiles p WHERE p.id = auth.uid())
  );

-- 2. User Roles: read own or ops; NEVER writable from client JWT
CREATE POLICY "user_roles_select_own_or_ops"
  ON public.user_roles FOR SELECT TO authenticated
  USING (
    user_id = auth.uid()
    OR private.has_citywide_ops_role()
  );

-- 3. Staff Invitations: readable only by invitation admins
CREATE POLICY "staff_invitations_select_admins"
  ON public.staff_invitations FOR SELECT TO authenticated
  USING (private.has_citywide_ops_role());

-- 4. Geography & Reference Tables
CREATE POLICY "wards_select_active"
  ON public.wards FOR SELECT TO authenticated
  USING (is_active = true OR private.has_citywide_ops_role());

CREATE POLICY "wards_manage_admins"
  ON public.wards FOR ALL TO authenticated
  USING (private.has_any_role(ARRAY['super_admin', 'commissioner']::public.app_role[]))
  WITH CHECK (private.has_any_role(ARRAY['super_admin', 'commissioner']::public.app_role[]));

CREATE POLICY "ward_boundary_versions_select_ops"
  ON public.ward_boundary_versions FOR SELECT TO authenticated
  USING (private.has_any_role(ARRAY['super_admin', 'commissioner', 'sanitation_officer', 'ward_officer', 'supervisor']::public.app_role[]));

CREATE POLICY "ward_boundary_versions_manage_admins"
  ON public.ward_boundary_versions FOR ALL TO authenticated
  USING (private.has_any_role(ARRAY['super_admin', 'commissioner']::public.app_role[]))
  WITH CHECK (private.has_any_role(ARRAY['super_admin', 'commissioner']::public.app_role[]));

CREATE POLICY "localities_select_active"
  ON public.localities FOR SELECT TO authenticated
  USING (is_active = true OR private.has_citywide_ops_role());

CREATE POLICY "localities_manage_admins"
  ON public.localities FOR ALL TO authenticated
  USING (private.has_any_role(ARRAY['super_admin', 'commissioner', 'sanitation_officer']::public.app_role[]))
  WITH CHECK (private.has_any_role(ARRAY['super_admin', 'commissioner', 'sanitation_officer']::public.app_role[]));

CREATE POLICY "waste_categories_select_all"
  ON public.waste_categories FOR SELECT TO authenticated
  USING (is_active = true OR private.has_citywide_ops_role());

CREATE POLICY "waste_categories_manage_admins"
  ON public.waste_categories FOR ALL TO authenticated
  USING (private.has_any_role(ARRAY['super_admin', 'commissioner']::public.app_role[]))
  WITH CHECK (private.has_any_role(ARRAY['super_admin', 'commissioner']::public.app_role[]));

CREATE POLICY "service_targets_select_staff_ops"
  ON public.service_targets FOR SELECT TO authenticated
  USING (private.has_any_role(ARRAY['super_admin', 'commissioner', 'sanitation_officer', 'ward_officer', 'supervisor']::public.app_role[]));

CREATE POLICY "service_targets_manage_admins"
  ON public.service_targets FOR ALL TO authenticated
  USING (private.has_any_role(ARRAY['super_admin', 'commissioner']::public.app_role[]))
  WITH CHECK (private.has_any_role(ARRAY['super_admin', 'commissioner']::public.app_role[]));

-- 5. Waste Reports & Related Complaint Tables (strictly scoped; mutations go through RPCs)
CREATE POLICY "waste_reports_select_scoped"
  ON public.waste_reports FOR SELECT TO authenticated
  USING (
    soft_deleted_at IS NULL
    AND (
      private.is_report_owner(id)
      OR private.has_citywide_ops_role()
      OR private.can_access_ward(ward_id)
      OR private.is_assigned_worker_for_report(id)
    )
  );

CREATE POLICY "report_media_select_scoped"
  ON public.report_media FOR SELECT TO authenticated
  USING (
    private.is_report_owner(report_id)
    OR private.has_citywide_ops_role()
    OR EXISTS (
      SELECT 1 FROM public.waste_reports wr
      WHERE wr.id = report_id
        AND (private.can_access_ward(wr.ward_id) OR private.is_assigned_worker_for_report(wr.id))
    )
  );

CREATE POLICY "report_location_history_select_scoped"
  ON public.report_location_history FOR SELECT TO authenticated
  USING (
    private.is_report_owner(report_id)
    OR private.has_citywide_ops_role()
    OR EXISTS (
      SELECT 1 FROM public.waste_reports wr
      WHERE wr.id = report_id
        AND (private.can_access_ward(wr.ward_id) OR private.is_assigned_worker_for_report(wr.id))
    )
  );

CREATE POLICY "report_status_history_select_scoped"
  ON public.report_status_history FOR SELECT TO authenticated
  USING (
    private.is_report_owner(report_id)
    OR private.has_citywide_ops_role()
    OR EXISTS (
      SELECT 1 FROM public.waste_reports wr
      WHERE wr.id = report_id
        AND (private.can_access_ward(wr.ward_id) OR private.is_assigned_worker_for_report(wr.id))
    )
  );

CREATE POLICY "report_events_select_scoped"
  ON public.report_events FOR SELECT TO authenticated
  USING (
    (is_citizen_visible = true AND private.is_report_owner(report_id))
    OR private.has_citywide_ops_role()
    OR EXISTS (
      SELECT 1 FROM public.waste_reports wr
      WHERE wr.id = report_id
        AND (private.can_access_ward(wr.ward_id) OR private.is_assigned_worker_for_report(wr.id))
    )
  );

CREATE POLICY "report_duplicates_select_ops"
  ON public.report_duplicates FOR SELECT TO authenticated
  USING (
    private.has_citywide_ops_role()
    OR EXISTS (
      SELECT 1 FROM public.waste_reports wr
      WHERE wr.id = duplicate_report_id AND private.can_access_ward(wr.ward_id)
    )
  );

-- 6. Workforce & Evidence
CREATE POLICY "sanitation_teams_select_staff_ops"
  ON public.sanitation_teams FOR SELECT TO authenticated
  USING (
    private.has_citywide_ops_role()
    OR private.can_access_ward(ward_id)
    OR EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.team_id = id AND tm.user_id = auth.uid() AND tm.is_active = true)
  );

CREATE POLICY "sanitation_teams_manage_admins"
  ON public.sanitation_teams FOR ALL TO authenticated
  USING (private.has_citywide_ops_role())
  WITH CHECK (private.has_citywide_ops_role());

CREATE POLICY "team_members_select_staff_ops"
  ON public.team_members FOR SELECT TO authenticated
  USING (
    user_id = auth.uid()
    OR private.has_citywide_ops_role()
    OR EXISTS (SELECT 1 FROM public.sanitation_teams st WHERE st.id = team_id AND private.can_access_ward(st.ward_id))
  );

CREATE POLICY "assignments_select_scoped"
  ON public.assignments FOR SELECT TO authenticated
  USING (
    private.is_active_user() AND (
      assigned_worker_id = auth.uid()
      OR supervisor_id = auth.uid()
      OR private.has_citywide_ops_role()
      OR EXISTS (SELECT 1 FROM public.waste_reports wr WHERE wr.id = report_id AND private.can_access_ward(wr.ward_id))
      OR EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.team_id = team_id AND tm.user_id = auth.uid() AND tm.is_active = true AND tm.member_role = 'supervisor')
    )
  );

CREATE POLICY "assignment_history_select_scoped"
  ON public.assignment_history FOR SELECT TO authenticated
  USING (
    private.has_citywide_ops_role()
    OR private.is_assigned_worker_for_report(report_id)
    OR EXISTS (SELECT 1 FROM public.waste_reports wr WHERE wr.id = report_id AND private.can_access_ward(wr.ward_id))
  );

CREATE POLICY "task_checklists_select_scoped"
  ON public.task_checklists FOR SELECT TO authenticated
  USING (
    private.has_citywide_ops_role()
    OR private.is_assigned_worker_for_report(report_id)
    OR EXISTS (SELECT 1 FROM public.waste_reports wr WHERE wr.id = report_id AND private.can_access_ward(wr.ward_id))
  );

CREATE POLICY "task_evidence_select_scoped"
  ON public.task_evidence FOR SELECT TO authenticated
  USING (
    private.has_citywide_ops_role()
    OR private.is_assigned_worker_for_report(report_id)
    OR EXISTS (SELECT 1 FROM public.waste_reports wr WHERE wr.id = report_id AND private.can_access_ward(wr.ward_id))
  );

CREATE POLICY "cleanup_verifications_select_scoped"
  ON public.cleanup_verifications FOR SELECT TO authenticated
  USING (
    private.has_citywide_ops_role()
    OR private.is_assigned_worker_for_report(report_id)
    OR EXISTS (SELECT 1 FROM public.waste_reports wr WHERE wr.id = report_id AND private.can_access_ward(wr.ward_id))
  );

-- 7. Notifications
CREATE POLICY "notifications_select_own"
  ON public.notifications FOR SELECT TO authenticated
  USING (recipient_id = auth.uid() AND private.is_active_user());

CREATE POLICY "notifications_mark_read_own"
  ON public.notifications FOR UPDATE TO authenticated
  USING (recipient_id = auth.uid() AND private.is_active_user())
  WITH CHECK (recipient_id = auth.uid());

CREATE POLICY "notification_devices_manage_own"
  ON public.notification_devices FOR ALL TO authenticated
  USING (user_id = auth.uid() AND private.is_active_user())
  WITH CHECK (user_id = auth.uid() AND private.is_active_user());

CREATE POLICY "notification_outbox_select_admins"
  ON public.notification_outbox FOR SELECT TO authenticated
  USING (private.has_any_role(ARRAY['super_admin', 'commissioner', 'sanitation_officer']::public.app_role[]));

CREATE POLICY "notification_deliveries_select_admins"
  ON public.notification_deliveries FOR SELECT TO authenticated
  USING (private.has_any_role(ARRAY['super_admin', 'commissioner', 'sanitation_officer']::public.app_role[]));

-- 8. Security & Compliance
CREATE POLICY "audit_logs_select_senior_admins"
  ON public.audit_logs FOR SELECT TO authenticated
  USING (private.has_any_role(ARRAY['super_admin', 'commissioner', 'sanitation_officer']::public.app_role[]));

CREATE POLICY "data_access_logs_select_senior_admins"
  ON public.data_access_logs FOR SELECT TO authenticated
  USING (private.has_any_role(ARRAY['super_admin', 'commissioner']::public.app_role[]));

CREATE POLICY "consent_records_own"
  ON public.consent_records FOR ALL TO authenticated
  USING (user_id = auth.uid())
  WITH CHECK (user_id = auth.uid());

CREATE POLICY "data_subject_requests_select_own_or_admin"
  ON public.data_subject_requests FOR SELECT TO authenticated
  USING (user_id = auth.uid() OR private.has_any_role(ARRAY['super_admin', 'commissioner']::public.app_role[]));

CREATE POLICY "data_subject_requests_insert_own"
  ON public.data_subject_requests FOR INSERT TO authenticated
  WITH CHECK (user_id = auth.uid());

-- 9. Operations & Sync
CREATE POLICY "system_incidents_select_ops"
  ON public.system_incidents FOR SELECT TO authenticated
  USING (private.has_citywide_ops_role());

CREATE POLICY "job_execution_logs_select_admins"
  ON public.job_execution_logs FOR SELECT TO authenticated
  USING (private.has_any_role(ARRAY['super_admin', 'commissioner']::public.app_role[]));

CREATE POLICY "report_sla_events_select_scoped"
  ON public.report_sla_events FOR SELECT TO authenticated
  USING (
    private.has_citywide_ops_role()
    OR EXISTS (SELECT 1 FROM public.waste_reports wr WHERE wr.id = report_id AND private.can_access_ward(wr.ward_id))
  );

CREATE POLICY "configuration_history_select_admins"
  ON public.configuration_history FOR SELECT TO authenticated
  USING (private.has_any_role(ARRAY['super_admin', 'commissioner']::public.app_role[]));

CREATE POLICY "device_registrations_select_own_or_admin"
  ON public.device_registrations FOR SELECT TO authenticated
  USING (user_id = auth.uid() OR private.has_any_role(ARRAY['super_admin', 'commissioner']::public.app_role[]));

CREATE POLICY "sync_operations_select_own_or_admin"
  ON public.sync_operations FOR SELECT TO authenticated
  USING (user_id = auth.uid() OR private.has_any_role(ARRAY['super_admin', 'commissioner']::public.app_role[]));
