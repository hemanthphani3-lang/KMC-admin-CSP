-- Phase 1 Migration 0005: Notifications, Security/Compliance, Operations, and Synchronization
-- Tables: notifications, notification_devices, notification_outbox, notification_deliveries,
--         audit_logs, data_access_logs, consent_records, data_subject_requests,
--         system_incidents, job_execution_logs, report_sla_events, configuration_history,
--         device_registrations, sync_operations

SET search_path = public, extensions, pg_temp;

CREATE TABLE public.notifications (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  recipient_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  report_id UUID REFERENCES public.waste_reports(id) ON DELETE SET NULL,
  notification_type TEXT NOT NULL,
  title_en TEXT NOT NULL,
  body_en TEXT NOT NULL,
  title_te TEXT,
  body_te TEXT,
  action_route TEXT,
  is_read BOOLEAN NOT NULL DEFAULT false,
  read_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_notifications_recipient_unread ON public.notifications (recipient_id, is_read, created_at DESC);

CREATE TABLE public.notification_devices (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  app_kind TEXT NOT NULL CHECK (app_kind IN ('citizen_app', 'staff_app', 'admin_web')),
  platform TEXT NOT NULL CHECK (platform IN ('android', 'ios', 'web')),
  transport public.notification_channel NOT NULL CHECK (transport <> 'email'),
  endpoint_or_token TEXT NOT NULL,
  vapid_p256dh TEXT,
  vapid_auth TEXT,
  device_installation_id TEXT NOT NULL,
  is_active BOOLEAN NOT NULL DEFAULT true,
  last_seen_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (user_id, app_kind, device_installation_id)
);

CREATE TRIGGER trg_notification_devices_updated_at
  BEFORE UPDATE ON public.notification_devices
  FOR EACH ROW EXECUTE FUNCTION private.set_updated_at();

CREATE TABLE public.notification_outbox (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  event_id UUID NOT NULL,
  dedupe_key TEXT NOT NULL UNIQUE,
  recipient_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  channel public.notification_channel NOT NULL,
  template_key TEXT NOT NULL,
  payload JSONB NOT NULL DEFAULT '{}'::jsonb,
  status public.outbox_status NOT NULL DEFAULT 'pending',
  retry_count INT NOT NULL DEFAULT 0 CHECK (retry_count >= 0),
  max_retries INT NOT NULL DEFAULT 5 CHECK (max_retries >= 1),
  next_attempt_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  last_attempt_at TIMESTAMPTZ,
  locked_at TIMESTAMPTZ,
  locked_by TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_notification_outbox_due
  ON public.notification_outbox (next_attempt_at, status)
  WHERE status IN ('pending', 'failed');

CREATE TRIGGER trg_notification_outbox_updated_at
  BEFORE UPDATE ON public.notification_outbox
  FOR EACH ROW EXECUTE FUNCTION private.set_updated_at();

CREATE TABLE public.notification_deliveries (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  outbox_id UUID NOT NULL REFERENCES public.notification_outbox(id) ON DELETE CASCADE,
  event_id UUID NOT NULL,
  recipient_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  channel public.notification_channel NOT NULL,
  device_id UUID REFERENCES public.notification_devices(id) ON DELETE SET NULL,
  delivery_state TEXT NOT NULL CHECK (delivery_state IN ('sent', 'delivered', 'failed', 'bounced', 'skipped_no_device')),
  attempt_number INT NOT NULL CHECK (attempt_number >= 1),
  provider_name TEXT,
  provider_message_id TEXT,
  provider_response JSONB,
  failure_reason TEXT,
  attempted_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  delivered_at TIMESTAMPTZ
);

CREATE INDEX idx_notification_deliveries_outbox ON public.notification_deliveries (outbox_id, attempt_number);

-- Security & Compliance
CREATE TABLE public.audit_logs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  request_id UUID,
  actor_id UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  actor_role public.app_role,
  action TEXT NOT NULL,
  resource_type TEXT NOT NULL,
  resource_id TEXT NOT NULL,
  outcome TEXT NOT NULL CHECK (outcome IN ('success', 'denied', 'error')),
  ip_address INET,
  user_agent TEXT,
  before_state JSONB,
  after_state JSONB,
  metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_audit_logs_created ON public.audit_logs (created_at DESC);
CREATE INDEX idx_audit_logs_actor ON public.audit_logs (actor_id, created_at DESC);
CREATE INDEX idx_audit_logs_resource ON public.audit_logs (resource_type, resource_id);

CREATE TABLE public.data_access_logs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  request_id UUID,
  actor_id UUID NOT NULL REFERENCES public.profiles(id),
  actor_role public.app_role NOT NULL,
  access_kind TEXT NOT NULL CHECK (access_kind IN ('export_csv', 'export_json', 'signed_media_url', 'pii_view', 'audit_view')),
  resource_scope TEXT NOT NULL,
  record_count INT CHECK (record_count IS NULL OR record_count >= 0),
  filter_criteria JSONB NOT NULL DEFAULT '{}'::jsonb,
  purpose_reason TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_data_access_logs_actor ON public.data_access_logs (actor_id, created_at DESC);

CREATE TABLE public.consent_records (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  consent_type TEXT NOT NULL CHECK (consent_type IN ('terms_of_service', 'privacy_notice', 'location_collection', 'push_notifications')),
  policy_version TEXT NOT NULL,
  granted BOOLEAN NOT NULL,
  granted_at TIMESTAMPTZ,
  withdrawn_at TIMESTAMPTZ,
  locale TEXT NOT NULL DEFAULT 'en' CHECK (locale IN ('en', 'te')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_consent_records_user ON public.consent_records (user_id, consent_type, created_at DESC);

CREATE TABLE public.data_subject_requests (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  request_type TEXT NOT NULL CHECK (request_type IN ('account_deletion', 'data_export', 'rectification')),
  status TEXT NOT NULL DEFAULT 'submitted' CHECK (status IN ('submitted', 'under_review', 'completed', 'rejected')),
  reason TEXT NOT NULL,
  reviewed_by UUID REFERENCES public.profiles(id),
  resolution_notes TEXT,
  requested_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  completed_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TRIGGER trg_data_subject_requests_updated_at
  BEFORE UPDATE ON public.data_subject_requests
  FOR EACH ROW EXECUTE FUNCTION private.set_updated_at();

-- Operations
CREATE TABLE public.system_incidents (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  incident_code TEXT NOT NULL UNIQUE,
  severity TEXT NOT NULL CHECK (severity IN ('sev1', 'sev2', 'sev3', 'sev4')),
  component TEXT NOT NULL CHECK (component IN ('database', 'storage', 'notifications', 'sync', 'intelligence_api', 'auth')),
  title TEXT NOT NULL,
  description TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'investigating', 'mitigated', 'resolved')),
  opened_by UUID REFERENCES public.profiles(id),
  resolved_by UUID REFERENCES public.profiles(id),
  opened_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  resolved_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TRIGGER trg_system_incidents_updated_at
  BEFORE UPDATE ON public.system_incidents
  FOR EACH ROW EXECUTE FUNCTION private.set_updated_at();

CREATE TABLE public.job_execution_logs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  job_name TEXT NOT NULL,
  run_key TEXT NOT NULL UNIQUE,
  status TEXT NOT NULL CHECK (status IN ('running', 'succeeded', 'failed', 'skipped_duplicate')),
  records_processed INT NOT NULL DEFAULT 0,
  records_failed INT NOT NULL DEFAULT 0,
  error_message TEXT,
  metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
  started_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  finished_at TIMESTAMPTZ
);

CREATE INDEX idx_job_execution_logs_name ON public.job_execution_logs (job_name, started_at DESC);

CREATE TABLE public.report_sla_events (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  report_id UUID NOT NULL REFERENCES public.waste_reports(id) ON DELETE CASCADE,
  assignment_id UUID REFERENCES public.assignments(id) ON DELETE SET NULL,
  sla_stage TEXT NOT NULL CHECK (sla_stage IN ('triage', 'assignment', 'resolution', 'verification')),
  event_kind TEXT NOT NULL CHECK (event_kind IN ('warning', 'breached', 'escalated', 'resolved_within_sla')),
  due_at TIMESTAMPTZ NOT NULL,
  triggered_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  escalated_to_role public.app_role,
  escalated_to_user_id UUID REFERENCES public.profiles(id),
  dedupe_key TEXT NOT NULL UNIQUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_report_sla_events_report ON public.report_sla_events (report_id, triggered_at DESC);

CREATE TABLE public.configuration_history (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  config_key TEXT NOT NULL,
  previous_value JSONB,
  new_value JSONB NOT NULL,
  change_reason TEXT NOT NULL,
  changed_by UUID NOT NULL REFERENCES public.profiles(id),
  changed_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_configuration_history_key ON public.configuration_history (config_key, changed_at DESC);

-- Synchronization
CREATE TABLE public.device_registrations (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  app_kind TEXT NOT NULL CHECK (app_kind IN ('citizen_app', 'staff_app')),
  device_installation_id TEXT NOT NULL,
  device_model TEXT,
  os_version TEXT,
  app_version TEXT,
  last_sync_at TIMESTAMPTZ,
  last_server_clock_offset_ms BIGINT,
  is_revoked BOOLEAN NOT NULL DEFAULT false,
  revoked_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (user_id, app_kind, device_installation_id)
);

CREATE TRIGGER trg_device_registrations_updated_at
  BEFORE UPDATE ON public.device_registrations
  FOR EACH ROW EXECUTE FUNCTION private.set_updated_at();

CREATE TABLE public.sync_operations (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  device_registration_id UUID REFERENCES public.device_registrations(id) ON DELETE SET NULL,
  client_operation_id UUID NOT NULL,
  operation_type TEXT NOT NULL CHECK (operation_type IN ('start_assignment', 'upload_evidence_meta', 'submit_checklist', 'submit_cleanup')),
  target_table TEXT NOT NULL,
  target_id UUID NOT NULL,
  expected_version INT,
  status public.sync_operation_status NOT NULL,
  server_message TEXT,
  client_timestamp TIMESTAMPTZ,
  server_received_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (user_id, client_operation_id)
);

CREATE INDEX idx_sync_operations_user_time ON public.sync_operations (user_id, server_received_at DESC);
