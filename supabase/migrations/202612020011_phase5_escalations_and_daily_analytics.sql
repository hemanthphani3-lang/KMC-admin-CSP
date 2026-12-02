-- Phase 5 & 6 Migration 0011: SLA Escalations, Stale Sync Monitoring, Dead-Letter Incident Alerting & Daily Analytics Snapshots

SET search_path = public, extensions, pg_temp;

CREATE TABLE IF NOT EXISTS public.daily_analytics_snapshots (
  snapshot_date DATE PRIMARY KEY,
  total_reports BIGINT NOT NULL DEFAULT 0,
  verified_reports BIGINT NOT NULL DEFAULT 0,
  resolved_reports BIGINT NOT NULL DEFAULT 0,
  overdue_reports BIGINT NOT NULL DEFAULT 0,
  rework_reports BIGINT NOT NULL DEFAULT 0,
  reopened_reports BIGINT NOT NULL DEFAULT 0,
  median_resolution_minutes NUMERIC(10, 2),
  p90_resolution_minutes NUMERIC(10, 2),
  computed_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

ALTER TABLE public.daily_analytics_snapshots ENABLE ROW LEVEL SECURITY;

CREATE POLICY "daily_analytics_snapshots_select_ops"
  ON public.daily_analytics_snapshots FOR SELECT TO authenticated
  USING (private.has_any_role(ARRAY['super_admin', 'commissioner', 'sanitation_officer', 'ward_officer', 'supervisor']::public.app_role[]));

CREATE OR REPLACE FUNCTION public.run_sla_escalation_and_analytics_cycle(
  p_run_key TEXT
)
RETURNS TABLE (
  job_status TEXT,
  escalations_created INT,
  dead_letter_incidents INT,
  stale_sync_devices INT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
DECLARE
  v_job_id UUID;
  v_esc_count INT := 0;
  v_dlq_count INT := 0;
  v_stale_count INT := 0;
  v_rec RECORD;
  v_officer_id UUID;
  v_event_id UUID;
  v_today DATE := (now() AT TIME ZONE 'Asia/Kolkata')::date;
BEGIN
  INSERT INTO public.job_execution_logs (job_name, run_key, status)
  VALUES ('run_sla_escalation_and_analytics_cycle', p_run_key, 'running')
  ON CONFLICT (run_key) DO NOTHING
  RETURNING id INTO v_job_id;

  IF v_job_id IS NULL THEN
    RETURN QUERY SELECT 'skipped_duplicate'::TEXT, 0, 0, 0;
    RETURN;
  END IF;

  -- 1. Escalate reports overdue beyond escalation_after_minutes
  FOR v_rec IN
    SELECT wr.id AS report_id, wr.tracking_number, wr.ward_id, wr.sla_due_at, wr.active_assignment_id
    FROM public.waste_reports wr
    WHERE wr.soft_deleted_at IS NULL
      AND wr.status NOT IN ('resolved', 'rejected', 'duplicate')
      AND wr.sla_due_at IS NOT NULL
      AND now() > wr.sla_due_at + interval '2 hours'
  LOOP
    SELECT ur.user_id INTO v_officer_id
    FROM public.user_roles ur
    JOIN public.profiles p ON p.id = ur.user_id
    WHERE ur.is_active = true
      AND ur.revoked_at IS NULL
      AND p.account_status = 'active'
      AND (
        (ur.role = 'ward_officer' AND ur.ward_id = v_rec.ward_id)
        OR ur.role = 'sanitation_officer'
      )
    ORDER BY CASE ur.role WHEN 'ward_officer' THEN 1 ELSE 2 END
    LIMIT 1;

    INSERT INTO public.report_sla_events (
      report_id, assignment_id, sla_stage, event_kind, due_at,
      escalated_to_role, escalated_to_user_id, dedupe_key
    ) VALUES (
      v_rec.report_id,
      v_rec.active_assignment_id,
      'resolution',
      'escalated',
      v_rec.sla_due_at,
      'sanitation_officer',
      v_officer_id,
      'sla_esc:' || v_rec.report_id::text || ':' || to_char(v_today, 'YYYYMMDD')
    )
    ON CONFLICT (dedupe_key) DO NOTHING;

    IF FOUND THEN
      v_esc_count := v_esc_count + 1;
      IF v_officer_id IS NOT NULL THEN
        v_event_id := gen_random_uuid();
        INSERT INTO public.notification_outbox (
          event_id, dedupe_key, recipient_id, channel, template_key, payload
        ) VALUES (
          v_event_id,
          'sla_esc_notif:' || v_rec.report_id::text || ':' || to_char(v_today, 'YYYYMMDD'),
          v_officer_id,
          'in_app',
          'sla.breached_escalation',
          jsonb_build_object('report_id', v_rec.report_id, 'tracking_number', v_rec.tracking_number)
        )
        ON CONFLICT (dedupe_key) DO NOTHING;
      END IF;
    END IF;
  END LOOP;

  -- 2. Open operational incident if dead-letter notifications accumulate
  SELECT count(*)::int INTO v_dlq_count
  FROM public.notification_outbox
  WHERE status = 'dead_letter'
    AND updated_at >= now() - interval '24 hours';

  IF v_dlq_count >= 10 THEN
    INSERT INTO public.system_incidents (
      incident_code, severity, component, title, description, status
    ) VALUES (
      'DLQ-' || to_char(v_today, 'YYYYMMDD'),
      'sev2',
      'notifications',
      'Elevated Notification Outbox Dead-Letter Count',
      format('%s outbox items entered dead_letter in the last 24h.', v_dlq_count),
      'open'
    )
    ON CONFLICT (incident_code) DO NOTHING;
  END IF;

  -- 3. Count active staff devices showing severe clock skew (> 5 min) or prolonged stale sync (> 48h)
  SELECT count(*)::int INTO v_stale_count
  FROM public.device_registrations dr
  WHERE dr.is_revoked = false
    AND dr.app_kind = 'staff_app'
    AND (
      abs(COALESCE(dr.last_server_clock_offset_ms, 0)) > 300000
      OR (dr.last_sync_at IS NOT NULL AND dr.last_sync_at < now() - interval '48 hours')
    );

  -- 4. Upsert daily snapshot (never fabricates metrics)
  INSERT INTO public.daily_analytics_snapshots (
    snapshot_date, total_reports, verified_reports, resolved_reports,
    overdue_reports, rework_reports, reopened_reports,
    median_resolution_minutes, p90_resolution_minutes, computed_at
  )
  SELECT
    v_today,
    count(*),
    count(*) FILTER (WHERE status NOT IN ('submitted', 'under_review', 'rejected', 'duplicate')),
    count(*) FILTER (WHERE status = 'resolved'),
    count(*) FILTER (WHERE status NOT IN ('resolved', 'rejected', 'duplicate') AND sla_due_at IS NOT NULL AND now() > sla_due_at),
    count(*) FILTER (WHERE rework_count > 0),
    count(*) FILTER (WHERE reopen_count > 0),
    round((percentile_cont(0.5) WITHIN GROUP (ORDER BY EXTRACT(EPOCH FROM (resolved_at - submitted_at)) / 60.0) FILTER (WHERE resolved_at IS NOT NULL))::numeric, 2),
    round((percentile_cont(0.9) WITHIN GROUP (ORDER BY EXTRACT(EPOCH FROM (resolved_at - submitted_at)) / 60.0) FILTER (WHERE resolved_at IS NOT NULL))::numeric, 2),
    now()
  FROM public.waste_reports
  WHERE soft_deleted_at IS NULL
  ON CONFLICT (snapshot_date) DO UPDATE
    SET total_reports = EXCLUDED.total_reports,
        verified_reports = EXCLUDED.verified_reports,
        resolved_reports = EXCLUDED.resolved_reports,
        overdue_reports = EXCLUDED.overdue_reports,
        rework_reports = EXCLUDED.rework_reports,
        reopened_reports = EXCLUDED.reopened_reports,
        median_resolution_minutes = EXCLUDED.median_resolution_minutes,
        p90_resolution_minutes = EXCLUDED.p90_resolution_minutes,
        computed_at = now();

  UPDATE public.job_execution_logs
  SET status = 'succeeded',
      records_processed = v_esc_count + v_stale_count,
      finished_at = now(),
      metadata = jsonb_build_object(
        'escalations_created', v_esc_count,
        'dead_letter_24h', v_dlq_count,
        'stale_sync_devices', v_stale_count
      )
  WHERE id = v_job_id;

  RETURN QUERY SELECT 'succeeded'::TEXT, v_esc_count, v_dlq_count, v_stale_count;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.run_sla_escalation_and_analytics_cycle(TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.run_sla_escalation_and_analytics_cycle(TEXT) TO service_role;
