-- Phase 1 Migration 0009: Idempotent Maintenance Jobs & Outbox Batch Claiming Helpers

SET search_path = public, extensions, pg_temp;

CREATE OR REPLACE FUNCTION public.claim_notification_outbox_batch(
  p_worker_id TEXT,
  p_batch_size INT DEFAULT 25
)
RETURNS SETOF public.notification_outbox
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
BEGIN
  RETURN QUERY
  WITH due AS (
    SELECT no.id
    FROM public.notification_outbox no
    WHERE no.status IN ('pending', 'failed')
      AND no.next_attempt_at <= now()
      AND no.retry_count < no.max_retries
    ORDER BY no.next_attempt_at ASC
    LIMIT LEAST(GREATEST(p_batch_size, 1), 100)
    FOR UPDATE SKIP LOCKED
  )
  UPDATE public.notification_outbox no
  SET status = 'processing',
      locked_at = now(),
      locked_by = p_worker_id
  FROM due
  WHERE no.id = due.id
  RETURNING no.*;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.claim_notification_outbox_batch(TEXT, INT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_notification_outbox_batch(TEXT, INT) TO service_role;

CREATE OR REPLACE FUNCTION public.run_maintenance_cycle(
  p_run_key TEXT
)
RETURNS TABLE (
  job_status TEXT,
  expired_invitations INT,
  overdue_events_created INT,
  verification_reminders_created INT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
DECLARE
  v_existing_job_id UUID;
  v_expired_count INT := 0;
  v_overdue_count INT := 0;
  v_reminder_count INT := 0;
  v_rec RECORD;
  v_event_id UUID;
BEGIN
  INSERT INTO public.job_execution_logs (job_name, run_key, status)
  VALUES ('run_maintenance_cycle', p_run_key, 'running')
  ON CONFLICT (run_key) DO NOTHING
  RETURNING id INTO v_existing_job_id;

  IF v_existing_job_id IS NULL THEN
    RETURN QUERY SELECT 'skipped_duplicate'::TEXT, 0, 0, 0;
    RETURN;
  END IF;

  -- 1. Expire pending staff invitations past expires_at
  UPDATE public.staff_invitations
  SET status = 'expired'
  WHERE status = 'pending'
    AND expires_at <= now();
  GET DIAGNOSTICS v_expired_count = ROW_COUNT;

  -- 2. Detect overdue active reports idempotently
  FOR v_rec IN
    SELECT wr.id AS report_id, wr.tracking_number, wr.ward_id, wr.sla_due_at, wr.active_assignment_id
    FROM public.waste_reports wr
    WHERE wr.soft_deleted_at IS NULL
      AND wr.status NOT IN ('resolved', 'rejected', 'duplicate')
      AND wr.sla_due_at IS NOT NULL
      AND now() > wr.sla_due_at
  LOOP
    INSERT INTO public.report_sla_events (
      report_id, assignment_id, sla_stage, event_kind, due_at, escalated_to_role, dedupe_key
    ) VALUES (
      v_rec.report_id,
      v_rec.active_assignment_id,
      'resolution',
      'breached',
      v_rec.sla_due_at,
      'ward_officer',
      'sla_breach:' || v_rec.report_id::text || ':' || to_char(v_rec.sla_due_at, 'YYYYMMDDHH24')
    )
    ON CONFLICT (dedupe_key) DO NOTHING;

    IF FOUND THEN
      v_overdue_count := v_overdue_count + 1;
    END IF;
  END LOOP;

  -- 3. Verification reminders for awaiting_verification > 4 hours
  FOR v_rec IN
    SELECT cv.report_id, cv.assignment_id, wr.tracking_number, a.supervisor_id
    FROM public.cleanup_verifications cv
    JOIN public.waste_reports wr ON wr.id = cv.report_id
    JOIN public.assignments a ON a.id = cv.assignment_id
    WHERE cv.decision = 'pending'
      AND wr.status = 'awaiting_verification'
      AND cv.submitted_at <= now() - interval '4 hours'
      AND a.supervisor_id IS NOT NULL
  LOOP
    v_event_id := gen_random_uuid();
    INSERT INTO public.notification_outbox (
      event_id, dedupe_key, recipient_id, channel, template_key, payload
    ) VALUES (
      v_event_id,
      'verify_rem:' || v_rec.report_id::text || ':' || to_char(now() AT TIME ZONE 'UTC', 'YYYYMMDDHH24'),
      v_rec.supervisor_id,
      'in_app',
      'cleanup.verification_reminder',
      jsonb_build_object('report_id', v_rec.report_id, 'tracking_number', v_rec.tracking_number)
    )
    ON CONFLICT (dedupe_key) DO NOTHING;

    IF FOUND THEN
      v_reminder_count := v_reminder_count + 1;
    END IF;
  END LOOP;

  UPDATE public.job_execution_logs
  SET status = 'succeeded',
      records_processed = v_expired_count + v_overdue_count + v_reminder_count,
      finished_at = now(),
      metadata = jsonb_build_object(
        'expired_invitations', v_expired_count,
        'overdue_events', v_overdue_count,
        'verification_reminders', v_reminder_count
      )
  WHERE id = v_existing_job_id;

  RETURN QUERY SELECT 'succeeded'::TEXT, v_expired_count, v_overdue_count, v_reminder_count;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.run_maintenance_cycle(TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.run_maintenance_cycle(TEXT) TO service_role;
