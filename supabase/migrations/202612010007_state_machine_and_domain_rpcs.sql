-- Phase 1 Migration 0007: Server-Side State Machine, Spatial Lookup, Assignments, Sync & Analytics RPCs

SET search_path = public, extensions, pg_temp;

CREATE OR REPLACE FUNCTION public.generate_tracking_number()
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
DECLARE
  v_seq BIGINT;
  v_year TEXT;
BEGIN
  v_seq := nextval('public.waste_report_tracking_seq');
  v_year := to_char(now() AT TIME ZONE 'Asia/Kolkata', 'YYYY');
  RETURN 'KMC-' || v_year || '-' || lpad(v_seq::text, 6, '0');
END;
$$;

CREATE OR REPLACE FUNCTION public.lookup_ward_for_point(
  p_lat DOUBLE PRECISION,
  p_lng DOUBLE PRECISION
)
RETURNS TABLE (
  ward_id UUID,
  ward_code TEXT,
  ward_name_en TEXT,
  geography_confirmed BOOLEAN,
  out_of_jurisdiction BOOLEAN
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
DECLARE
  v_point geometry(Point, 4326);
BEGIN
  v_point := ST_SetSRID(ST_MakePoint(p_lng, p_lat), 4326);

  RETURN QUERY
  SELECT
    w.id,
    w.ward_code,
    w.ward_name_en,
    (w.is_authoritative AND w.boundary_status = 'verified_official') AS geography_confirmed,
    false AS out_of_jurisdiction
  FROM public.wards w
  WHERE w.is_active = true
    AND w.boundary_geom IS NOT NULL
    AND ST_Contains(w.boundary_geom, v_point)
  ORDER BY w.is_authoritative DESC, w.ward_code ASC
  LIMIT 1;

  IF NOT FOUND THEN
    RETURN QUERY
    SELECT NULL::UUID, NULL::TEXT, NULL::TEXT, false, true;
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.create_citizen_report(
  p_idempotency_key UUID,
  p_category_id UUID,
  p_description TEXT,
  p_landmark_text TEXT,
  p_orig_lat DOUBLE PRECISION,
  p_orig_lng DOUBLE PRECISION,
  p_curr_lat DOUBLE PRECISION,
  p_curr_lng DOUBLE PRECISION,
  p_location_accuracy_m NUMERIC,
  p_location_source public.location_source_type,
  p_media JSONB DEFAULT '[]'::jsonb
)
RETURNS TABLE (
  report_id UUID,
  tracking_number TEXT,
  status public.report_status,
  ward_id UUID,
  geography_confirmed BOOLEAN,
  out_of_jurisdiction BOOLEAN,
  is_idempotent_replay BOOLEAN
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
DECLARE
  v_actor UUID := auth.uid();
  v_existing RECORD;
  v_category RECORD;
  v_ward RECORD;
  v_orig_geom geometry(Point, 4326);
  v_curr_geom geometry(Point, 4326);
  v_report_id UUID;
  v_tracking TEXT;
  v_event_id UUID := gen_random_uuid();
  v_media_item JSONB;
  v_sha TEXT;
  v_reused BOOLEAN;
  v_nearby_report RECORD;
BEGIN
  IF NOT private.has_any_role(ARRAY['citizen']::public.app_role[]) THEN
    RAISE EXCEPTION 'Only active verified citizens may submit reports' USING ERRCODE = '42501';
  END IF;

  SELECT wr.id, wr.tracking_number, wr.status, wr.ward_id, wr.geography_confirmed, wr.out_of_jurisdiction
  INTO v_existing
  FROM public.waste_reports wr
  WHERE wr.reporter_id = v_actor
    AND wr.idempotency_key = p_idempotency_key;

  IF FOUND THEN
    RETURN QUERY SELECT
      v_existing.id,
      v_existing.tracking_number,
      v_existing.status,
      v_existing.ward_id,
      v_existing.geography_confirmed,
      v_existing.out_of_jurisdiction,
      true;
    RETURN;
  END IF;

  SELECT wc.id, wc.default_priority, wc.is_active
  INTO v_category
  FROM public.waste_categories wc
  WHERE wc.id = p_category_id AND wc.is_active = true;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Invalid or inactive waste category' USING ERRCODE = '22023';
  END IF;

  v_orig_geom := ST_SetSRID(ST_MakePoint(p_orig_lng, p_orig_lat), 4326);
  v_curr_geom := ST_SetSRID(ST_MakePoint(p_curr_lng, p_curr_lat), 4326);

  SELECT * INTO v_ward FROM public.lookup_ward_for_point(p_curr_lat, p_curr_lng);
  v_tracking := public.generate_tracking_number();

  INSERT INTO public.waste_reports (
    tracking_number,
    idempotency_key,
    reporter_id,
    category_id,
    status,
    priority,
    description,
    landmark_text,
    original_location,
    current_location,
    location_accuracy_m,
    location_source,
    ward_id,
    geography_confirmed,
    out_of_jurisdiction
  ) VALUES (
    v_tracking,
    p_idempotency_key,
    v_actor,
    p_category_id,
    'submitted',
    v_category.default_priority,
    NULLIF(trim(COALESCE(p_description, '')), ''),
    NULLIF(trim(COALESCE(p_landmark_text, '')), ''),
    v_orig_geom,
    v_curr_geom,
    p_location_accuracy_m,
    p_location_source,
    v_ward.ward_id,
    COALESCE(v_ward.geography_confirmed, false),
    COALESCE(v_ward.out_of_jurisdiction, true)
  )
  RETURNING id INTO v_report_id;

  INSERT INTO public.report_location_history (
    report_id, changed_by, location, location_accuracy_m, location_source, ward_id, geography_confirmed, change_reason
  ) VALUES (
    v_report_id, v_actor, v_orig_geom, p_location_accuracy_m, p_location_source, v_ward.ward_id, COALESCE(v_ward.geography_confirmed, false), 'Initial submission'
  );

  IF NOT ST_Equals(v_orig_geom, v_curr_geom) THEN
    INSERT INTO public.report_location_history (
      report_id, changed_by, location, location_accuracy_m, location_source, ward_id, geography_confirmed, change_reason
    ) VALUES (
      v_report_id, v_actor, v_curr_geom, p_location_accuracy_m, 'manual_pin', v_ward.ward_id, COALESCE(v_ward.geography_confirmed, false), 'Citizen pin adjustment prior to submit'
    );
  END IF;

  IF jsonb_typeof(p_media) = 'array' THEN
    FOR v_media_item IN SELECT * FROM jsonb_array_elements(p_media)
    LOOP
      IF left(COALESCE(v_media_item ->> 'storagePath', ''), 37) <> (v_actor::text || '/') THEN
        RAISE EXCEPTION 'Invalid media storage path prefix for citizen actor' USING ERRCODE = '42501';
      END IF;
      v_sha := v_media_item ->> 'sha256Hash';
      SELECT EXISTS (
        SELECT 1 FROM public.report_media rm WHERE rm.sha256_hash = v_sha
      ) INTO v_reused;

      INSERT INTO public.report_media (
        report_id, uploaded_by, storage_path, mime_type, byte_size, sha256_hash,
        width_px, height_px, is_suspicious_reuse, upload_status
      ) VALUES (
        v_report_id,
        v_actor,
        v_media_item ->> 'storagePath',
        v_media_item ->> 'mimeType',
        (v_media_item ->> 'byteSize')::bigint,
        v_sha,
        NULLIF(v_media_item ->> 'widthPx', '')::int,
        NULLIF(v_media_item ->> 'heightPx', '')::int,
        v_reused,
        'uploaded'
      );
    END LOOP;
  END IF;

  INSERT INTO public.report_status_history (
    report_id, from_status, to_status, changed_by, actor_role, reason_code, reason_text, report_version
  ) VALUES (
    v_report_id, NULL, 'submitted', v_actor, 'citizen', 'CITIZEN_SUBMITTED', 'Report submitted by citizen', 1
  );

  INSERT INTO public.report_events (
    id, report_id, event_type, actor_id, actor_role, summary, reference_table, reference_id, is_citizen_visible
  ) VALUES (
    v_event_id, v_report_id, 'report.submitted', v_actor, 'citizen', 'Complaint submitted (' || v_tracking || ')', 'waste_reports', v_report_id, true
  );

  -- Flag potential spatial duplicate candidate within 35 meters over the past 7 days (never auto-deletes/rejects)
  SELECT wr.id, ST_Distance(wr.current_location::geography, v_curr_geom::geography) AS dist_m
  INTO v_nearby_report
  FROM public.waste_reports wr
  WHERE wr.id <> v_report_id
    AND wr.soft_deleted_at IS NULL
    AND wr.status NOT IN ('rejected', 'duplicate', 'resolved')
    AND wr.submitted_at >= now() - interval '7 days'
    AND ST_DWithin(wr.current_location::geography, v_curr_geom::geography, 35)
  ORDER BY dist_m ASC
  LIMIT 1;

  IF FOUND THEN
    INSERT INTO public.report_duplicates (
      duplicate_report_id, canonical_report_id, match_source, distance_meters, status
    ) VALUES (
      v_report_id, v_nearby_report.id, 'spatial_proximity', round(v_nearby_report.dist_m::numeric, 2), 'candidate'
    )
    ON CONFLICT (duplicate_report_id) DO NOTHING;
  END IF;

  INSERT INTO public.notification_outbox (
    event_id, dedupe_key, recipient_id, channel, template_key, payload
  ) VALUES
  (
    v_event_id,
    'submitted:' || v_report_id::text || ':in_app',
    v_actor,
    'in_app',
    'complaint.submitted',
    jsonb_build_object('report_id', v_report_id, 'tracking_number', v_tracking)
  ),
  (
    v_event_id,
    'submitted:' || v_report_id::text || ':email',
    v_actor,
    'email',
    'complaint.submitted',
    jsonb_build_object('report_id', v_report_id, 'tracking_number', v_tracking)
  );

  INSERT INTO public.audit_logs (
    actor_id, actor_role, action, resource_type, resource_id, outcome, after_state
  ) VALUES (
    v_actor, 'citizen', 'create_citizen_report', 'waste_reports', v_report_id::text, 'success',
    jsonb_build_object('tracking_number', v_tracking, 'ward_id', v_ward.ward_id, 'status', 'submitted')
  );

  RETURN QUERY SELECT
    v_report_id,
    v_tracking,
    'submitted'::public.report_status,
    v_ward.ward_id,
    COALESCE(v_ward.geography_confirmed, false),
    COALESCE(v_ward.out_of_jurisdiction, true),
    false;
END;
$$;

CREATE OR REPLACE FUNCTION public.update_citizen_report_location(
  p_report_id UUID,
  p_expected_version INT,
  p_lat DOUBLE PRECISION,
  p_lng DOUBLE PRECISION,
  p_accuracy_m NUMERIC,
  p_location_source public.location_source_type,
  p_change_reason TEXT
)
RETURNS TABLE (
  report_id UUID,
  new_version INT,
  ward_id UUID,
  geography_confirmed BOOLEAN
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
DECLARE
  v_actor UUID := auth.uid();
  v_report RECORD;
  v_ward RECORD;
  v_new_geom geometry(Point, 4326);
BEGIN
  IF NOT private.is_active_user() THEN
    RAISE EXCEPTION 'Account is not active' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_report FROM public.waste_reports WHERE id = p_report_id FOR UPDATE;
  IF NOT FOUND OR v_report.soft_deleted_at IS NOT NULL THEN
    RAISE EXCEPTION 'Report not found' USING ERRCODE = 'P0002';
  END IF;

  IF v_report.reporter_id <> v_actor THEN
    RAISE EXCEPTION 'Forbidden: only report owner may adjust citizen pin' USING ERRCODE = '42501';
  END IF;

  IF v_report.status NOT IN ('submitted', 'under_review') THEN
    RAISE EXCEPTION 'Location cannot be modified after verification/assignment' USING ERRCODE = '40001';
  END IF;

  IF v_report.version <> p_expected_version THEN
    RAISE EXCEPTION 'VERSION_CONFLICT' USING ERRCODE = '40001';
  END IF;

  v_new_geom := ST_SetSRID(ST_MakePoint(p_lng, p_lat), 4326);
  SELECT * INTO v_ward FROM public.lookup_ward_for_point(p_lat, p_lng);

  UPDATE public.waste_reports
  SET current_location = v_new_geom,
      location_accuracy_m = p_accuracy_m,
      location_source = p_location_source,
      ward_id = v_ward.ward_id,
      geography_confirmed = COALESCE(v_ward.geography_confirmed, false),
      out_of_jurisdiction = COALESCE(v_ward.out_of_jurisdiction, true),
      version = version + 1
  WHERE id = p_report_id;

  INSERT INTO public.report_location_history (
    report_id, changed_by, location, location_accuracy_m, location_source, ward_id, geography_confirmed, change_reason
  ) VALUES (
    p_report_id, v_actor, v_new_geom, p_accuracy_m, p_location_source, v_ward.ward_id, COALESCE(v_ward.geography_confirmed, false), p_change_reason
  );

  INSERT INTO public.report_events (
    report_id, event_type, actor_id, actor_role, summary, is_citizen_visible
  ) VALUES (
    p_report_id, 'report.location_corrected', v_actor, 'citizen', 'Location pin updated by citizen', true
  );

  RETURN QUERY SELECT p_report_id, v_report.version + 1, v_ward.ward_id, COALESCE(v_ward.geography_confirmed, false);
END;
$$;

CREATE OR REPLACE FUNCTION public.transition_waste_report(
  p_report_id UUID,
  p_to_status public.report_status,
  p_expected_version INT,
  p_reason_code TEXT DEFAULT NULL,
  p_reason_text TEXT DEFAULT NULL,
  p_canonical_report_id UUID DEFAULT NULL,
  p_priority public.report_priority DEFAULT NULL
)
RETURNS TABLE (
  report_id UUID,
  from_status public.report_status,
  to_status public.report_status,
  new_version INT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
DECLARE
  v_actor UUID := auth.uid();
  v_actor_role public.app_role;
  v_report RECORD;
  v_target RECORD;
  v_reopen_days INT := 7;
  v_new_version INT;
  v_event_id UUID := gen_random_uuid();
  v_sla_due TIMESTAMPTZ;
  v_verification RECORD;
BEGIN
  IF NOT private.is_active_user() THEN
    RAISE EXCEPTION 'Account is not active' USING ERRCODE = '42501';
  END IF;

  v_actor_role := private.primary_actor_role(v_actor);
  IF v_actor_role IS NULL THEN
    RAISE EXCEPTION 'No active role assigned' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_report FROM public.waste_reports WHERE id = p_report_id FOR UPDATE;
  IF NOT FOUND OR v_report.soft_deleted_at IS NOT NULL THEN
    RAISE EXCEPTION 'Report not found' USING ERRCODE = 'P0002';
  END IF;

  IF v_report.version <> p_expected_version THEN
    RAISE EXCEPTION 'VERSION_CONFLICT: expected %, actual %', p_expected_version, v_report.version
      USING ERRCODE = '40001';
  END IF;

  -- Strict state transition & role validation
  IF v_report.status = 'submitted' AND p_to_status = 'under_review' THEN
    IF NOT private.can_access_ward(v_report.ward_id) OR v_actor_role IN ('supervisor', 'sanitation_worker', 'citizen') THEN
      RAISE EXCEPTION 'Forbidden: actor cannot start review' USING ERRCODE = '42501';
    END IF;

  ELSIF v_report.status = 'under_review' AND p_to_status = 'verified' THEN
    IF NOT private.can_access_ward(v_report.ward_id) OR v_actor_role IN ('supervisor', 'sanitation_worker', 'citizen') THEN
      RAISE EXCEPTION 'Forbidden: actor cannot verify complaint' USING ERRCODE = '42501';
    END IF;

    SELECT st.* INTO v_target
    FROM public.service_targets st
    WHERE st.is_active = true
      AND (st.category_id = v_report.category_id OR st.category_id IS NULL)
      AND st.priority = COALESCE(p_priority, v_report.priority)
    ORDER BY st.category_id NULLS LAST
    LIMIT 1;

    v_sla_due := now() + make_interval(mins => COALESCE(v_target.resolution_sla_minutes, 1440));

    UPDATE public.waste_reports
    SET status = 'verified',
        priority = COALESCE(p_priority, priority),
        verified_at = now(),
        sla_due_at = COALESCE(sla_due_at, v_sla_due),
        version = version + 1
    WHERE id = p_report_id
    RETURNING version INTO v_new_version;

  ELSIF v_report.status = 'under_review' AND p_to_status = 'rejected' THEN
    IF NOT private.can_access_ward(v_report.ward_id) OR v_actor_role IN ('supervisor', 'sanitation_worker', 'citizen') THEN
      RAISE EXCEPTION 'Forbidden: actor cannot reject complaint' USING ERRCODE = '42501';
    END IF;
    IF p_reason_text IS NULL OR char_length(trim(p_reason_text)) < 10 THEN
      RAISE EXCEPTION 'Rejection requires reason_text >= 10 chars' USING ERRCODE = '22023';
    END IF;

    UPDATE public.waste_reports
    SET status = 'rejected',
        closed_by = v_actor,
        version = version + 1
    WHERE id = p_report_id
    RETURNING version INTO v_new_version;

  ELSIF v_report.status = 'verified' AND p_to_status = 'duplicate' THEN
    IF NOT private.can_access_ward(v_report.ward_id) OR v_actor_role IN ('supervisor', 'sanitation_worker', 'citizen') THEN
      RAISE EXCEPTION 'Forbidden: actor cannot link duplicate' USING ERRCODE = '42501';
    END IF;
    IF p_canonical_report_id IS NULL OR p_canonical_report_id = p_report_id THEN
      RAISE EXCEPTION 'Valid canonical_report_id is required' USING ERRCODE = '22023';
    END IF;
    IF p_reason_text IS NULL OR char_length(trim(p_reason_text)) < 10 THEN
      RAISE EXCEPTION 'Duplicate confirmation requires reason_text >= 10 chars' USING ERRCODE = '22023';
    END IF;

    PERFORM 1 FROM public.waste_reports WHERE id = p_canonical_report_id AND soft_deleted_at IS NULL;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Canonical report not found' USING ERRCODE = 'P0002';
    END IF;

    UPDATE public.waste_reports
    SET status = 'duplicate',
        canonical_report_id = p_canonical_report_id,
        closed_by = v_actor,
        version = version + 1
    WHERE id = p_report_id
    RETURNING version INTO v_new_version;

    INSERT INTO public.report_duplicates (
      duplicate_report_id, canonical_report_id, match_source, status, reviewed_by, review_notes, reviewed_at
    ) VALUES (
      p_report_id, p_canonical_report_id, 'officer_review', 'confirmed', v_actor, p_reason_text, now()
    )
    ON CONFLICT (duplicate_report_id) DO UPDATE
      SET canonical_report_id = EXCLUDED.canonical_report_id,
          status = 'confirmed',
          reviewed_by = EXCLUDED.reviewed_by,
          review_notes = EXCLUDED.review_notes,
          reviewed_at = EXCLUDED.reviewed_at;

  ELSIF v_report.status = 'awaiting_verification' AND p_to_status IN ('resolved', 'rework_required') THEN
    IF v_actor_role IN ('sanitation_worker', 'citizen') OR NOT private.can_access_ward(v_report.ward_id) THEN
      RAISE EXCEPTION 'Forbidden: workers and citizens cannot verify cleanup' USING ERRCODE = '42501';
    END IF;

    SELECT * INTO v_verification
    FROM public.cleanup_verifications cv
    WHERE cv.report_id = p_report_id AND cv.decision = 'pending'
    ORDER BY cv.submitted_at DESC
    LIMIT 1
    FOR UPDATE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'No pending cleanup verification record found' USING ERRCODE = '22023';
    END IF;

    IF v_verification.submitted_by = v_actor THEN
      RAISE EXCEPTION 'Forbidden: submitter cannot verify their own cleanup' USING ERRCODE = '42501';
    END IF;

    IF p_to_status = 'resolved' THEN
      UPDATE public.cleanup_verifications
      SET decision = 'approved',
          decision_reason = p_reason_text,
          verifier_id = v_actor,
          checklist_verified = true,
          evidence_verified = true,
          verified_at = now()
      WHERE id = v_verification.id;

      UPDATE public.assignments
      SET status = 'verified_resolved',
          version = version + 1
      WHERE id = v_verification.assignment_id;

      INSERT INTO public.assignment_history (
        assignment_id, report_id, action, actor_id, reason, assignment_version
      )
      SELECT a.id, a.report_id, 'verified', v_actor, COALESCE(p_reason_text, 'Cleanup verified'), a.version
      FROM public.assignments a WHERE a.id = v_verification.assignment_id;

      UPDATE public.waste_reports
      SET status = 'resolved',
          resolved_at = now(),
          closed_by = v_actor,
          version = version + 1
      WHERE id = p_report_id
      RETURNING version INTO v_new_version;
    ELSE
      IF p_reason_text IS NULL OR char_length(trim(p_reason_text)) < 10 THEN
        RAISE EXCEPTION 'Rework requires reason_text >= 10 chars' USING ERRCODE = '22023';
      END IF;

      UPDATE public.cleanup_verifications
      SET decision = 'rework_required',
          decision_reason = p_reason_text,
          verifier_id = v_actor,
          verified_at = now()
      WHERE id = v_verification.id;

      UPDATE public.assignments
      SET status = 'rework_required',
          version = version + 1
      WHERE id = v_verification.assignment_id;

      INSERT INTO public.assignment_history (
        assignment_id, report_id, action, actor_id, reason, assignment_version
      )
      SELECT a.id, a.report_id, 'rework_requested', v_actor, p_reason_text, a.version
      FROM public.assignments a WHERE a.id = v_verification.assignment_id;

      UPDATE public.waste_reports
      SET status = 'rework_required',
          rework_count = rework_count + 1,
          version = version + 1
      WHERE id = p_report_id
      RETURNING version INTO v_new_version;
    END IF;

  ELSIF v_report.status = 'resolved' AND p_to_status = 'reopened' THEN
    IF p_reason_text IS NULL OR char_length(trim(p_reason_text)) < 10 THEN
      RAISE EXCEPTION 'Reopen requires reason_text >= 10 chars' USING ERRCODE = '22023';
    END IF;

    IF v_actor_role = 'citizen' THEN
      IF v_report.reporter_id <> v_actor THEN
        RAISE EXCEPTION 'Forbidden: only report owner may reopen as citizen' USING ERRCODE = '42501';
      END IF;
      SELECT COALESCE(MAX(st.reopen_window_days), 7) INTO v_reopen_days
      FROM public.service_targets st WHERE st.is_active = true;
      IF v_report.resolved_at IS NULL OR now() > (v_report.resolved_at + make_interval(days => v_reopen_days)) THEN
        RAISE EXCEPTION 'Citizen reopen window has expired' USING ERRCODE = '22023';
      END IF;
    ELSIF v_actor_role = 'sanitation_worker' OR NOT private.can_access_ward(v_report.ward_id) THEN
      RAISE EXCEPTION 'Forbidden: unauthorized reopen' USING ERRCODE = '42501';
    END IF;

    UPDATE public.assignments
    SET is_current = false,
        version = version + 1
    WHERE report_id = p_report_id AND is_current = true;

    UPDATE public.waste_reports
    SET status = 'reopened',
        reopen_count = reopen_count + 1,
        active_assignment_id = NULL,
        version = version + 1
    WHERE id = p_report_id
    RETURNING version INTO v_new_version;

  ELSIF v_report.status = 'cleanup_submitted' AND p_to_status = 'awaiting_verification' THEN
    IF NOT private.can_access_ward(v_report.ward_id) OR v_actor_role IN ('sanitation_worker', 'citizen') THEN
      RAISE EXCEPTION 'Forbidden: actor cannot advance cleanup_submitted to awaiting_verification' USING ERRCODE = '42501';
    END IF;

    UPDATE public.waste_reports
    SET status = 'awaiting_verification',
        version = version + 1
    WHERE id = p_report_id
    RETURNING version INTO v_new_version;

  ELSIF v_report.status = 'reopened' AND p_to_status = 'under_review' THEN
    IF NOT private.can_access_ward(v_report.ward_id) OR v_actor_role IN ('supervisor', 'sanitation_worker', 'citizen') THEN
      RAISE EXCEPTION 'Forbidden: actor cannot triage reopened report' USING ERRCODE = '42501';
    END IF;

    UPDATE public.waste_reports
    SET status = 'under_review',
        version = version + 1
    WHERE id = p_report_id
    RETURNING version INTO v_new_version;

  ELSE
    RAISE EXCEPTION 'INVALID_TRANSITION from % to %', v_report.status, p_to_status USING ERRCODE = '40001';
  END IF;

  IF v_new_version IS NULL THEN
    UPDATE public.waste_reports
    SET status = p_to_status,
        version = version + 1
    WHERE id = p_report_id
    RETURNING version INTO v_new_version;
  END IF;

  INSERT INTO public.report_status_history (
    report_id, from_status, to_status, changed_by, actor_role, reason_code, reason_text, report_version
  ) VALUES (
    p_report_id, v_report.status, p_to_status, v_actor, v_actor_role, p_reason_code, p_reason_text, v_new_version
  );

  INSERT INTO public.report_events (
    id, report_id, event_type, actor_id, actor_role, summary, reference_table, reference_id, is_citizen_visible
  ) VALUES (
    v_event_id,
    p_report_id,
    'report.status_' || p_to_status::text,
    v_actor,
    v_actor_role,
    'Status changed from ' || v_report.status::text || ' to ' || p_to_status::text,
    'waste_reports',
    p_report_id,
    p_to_status IN ('under_review', 'verified', 'rejected', 'duplicate', 'assigned', 'in_progress', 'resolved', 'reopened')
  );

  INSERT INTO public.audit_logs (
    actor_id, actor_role, action, resource_type, resource_id, outcome,
    before_state, after_state
  ) VALUES (
    v_actor, v_actor_role, 'transition_waste_report', 'waste_reports', p_report_id::text, 'success',
    jsonb_build_object('status', v_report.status, 'version', v_report.version),
    jsonb_build_object('status', p_to_status, 'version', v_new_version, 'reason_code', p_reason_code)
  );

  IF p_to_status IN ('verified', 'rejected', 'duplicate', 'resolved', 'reopened') THEN
    INSERT INTO public.notification_outbox (
      event_id, dedupe_key, recipient_id, channel, template_key, payload
    ) VALUES (
      v_event_id,
      'transition:' || p_report_id::text || ':' || v_new_version::text || ':in_app',
      v_report.reporter_id,
      'in_app',
      'complaint.' || p_to_status::text,
      jsonb_build_object('report_id', p_report_id, 'tracking_number', v_report.tracking_number, 'status', p_to_status)
    );
  END IF;

  RETURN QUERY SELECT p_report_id, v_report.status, p_to_status, v_new_version;
END;
$$;

CREATE OR REPLACE FUNCTION public.assign_waste_report(
  p_report_id UUID,
  p_expected_report_version INT,
  p_team_id UUID DEFAULT NULL,
  p_assigned_worker_id UUID DEFAULT NULL,
  p_supervisor_id UUID DEFAULT NULL,
  p_priority public.report_priority DEFAULT NULL,
  p_instructions TEXT DEFAULT NULL,
  p_due_at TIMESTAMPTZ DEFAULT NULL
)
RETURNS TABLE (
  assignment_id UUID,
  report_id UUID,
  new_report_version INT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
DECLARE
  v_actor UUID := auth.uid();
  v_actor_role public.app_role;
  v_report RECORD;
  v_prev_assignment RECORD;
  v_new_assignment_id UUID;
  v_new_report_version INT;
  v_team_ward UUID;
  v_event_id UUID := gen_random_uuid();
BEGIN
  IF NOT private.is_active_user() THEN
    RAISE EXCEPTION 'Account is not active' USING ERRCODE = '42501';
  END IF;

  v_actor_role := private.primary_actor_role(v_actor);
  IF v_actor_role IN ('sanitation_worker', 'citizen') OR v_actor_role IS NULL THEN
    RAISE EXCEPTION 'Forbidden: cannot assign reports' USING ERRCODE = '42501';
  END IF;

  IF p_team_id IS NULL AND p_assigned_worker_id IS NULL THEN
    RAISE EXCEPTION 'Either team_id or assigned_worker_id must be specified' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_report FROM public.waste_reports WHERE id = p_report_id FOR UPDATE;
  IF NOT FOUND OR v_report.soft_deleted_at IS NOT NULL THEN
    RAISE EXCEPTION 'Report not found' USING ERRCODE = 'P0002';
  END IF;

  IF NOT private.can_access_ward(v_report.ward_id) THEN
    RAISE EXCEPTION 'Forbidden: cross-ward assignment denied' USING ERRCODE = '42501';
  END IF;

  IF v_report.version <> p_expected_report_version THEN
    RAISE EXCEPTION 'VERSION_CONFLICT' USING ERRCODE = '40001';
  END IF;

  IF v_report.status NOT IN ('verified', 'assigned', 'rework_required') THEN
    RAISE EXCEPTION 'Report status % cannot be assigned', v_report.status USING ERRCODE = '40001';
  END IF;

  IF p_team_id IS NOT NULL THEN
    SELECT st.ward_id INTO v_team_ward FROM public.sanitation_teams st WHERE st.id = p_team_id AND st.is_active = true;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Team not found or inactive' USING ERRCODE = '22023';
    END IF;
    IF v_report.ward_id IS NOT NULL AND v_team_ward <> v_report.ward_id THEN
      RAISE EXCEPTION 'Assigned team ward does not match report ward' USING ERRCODE = '22023';
    END IF;
  END IF;

  IF p_assigned_worker_id IS NOT NULL THEN
    PERFORM 1
    FROM public.profiles p
    JOIN public.user_roles ur ON ur.user_id = p.id
    WHERE p.id = p_assigned_worker_id
      AND p.account_status = 'active'
      AND ur.is_active = true
      AND ur.revoked_at IS NULL
      AND ur.role IN ('sanitation_worker', 'supervisor');
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Target worker is not active or lacks staff role' USING ERRCODE = '22023';
    END IF;
  END IF;

  SELECT * INTO v_prev_assignment
  FROM public.assignments a
  WHERE a.report_id = p_report_id AND a.is_current = true
  FOR UPDATE;

  IF FOUND THEN
    UPDATE public.assignments
    SET is_current = false,
        status = 'reassigned',
        revoked_at = now(),
        revoked_reason = 'Reassigned to updated worker/team',
        version = version + 1
    WHERE id = v_prev_assignment.id;

    INSERT INTO public.assignment_history (
      assignment_id, report_id, action, previous_worker_id, new_worker_id,
      previous_team_id, new_team_id, actor_id, reason, assignment_version
    ) VALUES (
      v_prev_assignment.id, p_report_id, 'reassigned', v_prev_assignment.assigned_worker_id,
      p_assigned_worker_id, v_prev_assignment.team_id, p_team_id, v_actor, 'Reassigned', v_prev_assignment.version + 1
    );
  END IF;

  INSERT INTO public.assignments (
    report_id, team_id, assigned_worker_id, supervisor_id, assigned_by,
    status, priority, instructions, due_at, is_current
  ) VALUES (
    p_report_id,
    p_team_id,
    p_assigned_worker_id,
    p_supervisor_id,
    v_actor,
    CASE WHEN v_report.status = 'rework_required' THEN 'rework_required'::public.assignment_status_type ELSE 'active'::public.assignment_status_type END,
    COALESCE(p_priority, v_report.priority),
    p_instructions,
    COALESCE(p_due_at, v_report.sla_due_at),
    true
  )
  RETURNING id INTO v_new_assignment_id;

  INSERT INTO public.task_checklists (assignment_id, report_id, step_code, step_label_en, step_label_te, is_required)
  VALUES
    (v_new_assignment_id, p_report_id, 'ARRIVE_VERIFY_SITE', 'Confirm waste site arrival and capture BEFORE photo', 'స్థలానికి చేరుకుని శుభ్రతకు ముందు ఫోటో తీయండి', true),
    (v_new_assignment_id, p_report_id, 'CLEAR_AND_SANITIZE', 'Clear waste safely and sanitize surrounding area', 'వ్యర్థాలను శుభ్రంగా తొలగించి పరిసరాలను శుభ్రపరచండి', true),
    (v_new_assignment_id, p_report_id, 'CAPTURE_AFTER_EVIDENCE', 'Capture AFTER cleanup verification photo', 'శుభ్రత తర్వాత ఫోటో తీయండి', true);

  INSERT INTO public.assignment_history (
    assignment_id, report_id, action, new_worker_id, new_team_id, actor_id, reason, assignment_version
  ) VALUES (
    v_new_assignment_id, p_report_id, 'created', p_assigned_worker_id, p_team_id, v_actor, p_instructions, 1
  );

  UPDATE public.waste_reports
  SET status = CASE WHEN status = 'verified' THEN 'assigned'::public.report_status ELSE status END,
      assigned_at = COALESCE(assigned_at, now()),
      active_assignment_id = v_new_assignment_id,
      priority = COALESCE(p_priority, priority),
      version = version + 1
  WHERE id = p_report_id
  RETURNING version INTO v_new_report_version;

  IF v_report.status = 'verified' THEN
    INSERT INTO public.report_status_history (
      report_id, from_status, to_status, changed_by, actor_role, reason_code, reason_text, report_version
    ) VALUES (
      p_report_id, 'verified', 'assigned', v_actor, v_actor_role, 'WORKFORCE_ASSIGNED', p_instructions, v_new_report_version
    );
  END IF;

  IF p_assigned_worker_id IS NOT NULL THEN
    INSERT INTO public.notification_outbox (
      event_id, dedupe_key, recipient_id, channel, template_key, payload
    ) VALUES (
      v_event_id,
      'assign:' || v_new_assignment_id::text || ':in_app',
      p_assigned_worker_id,
      'in_app',
      'assignment.dispatched',
      jsonb_build_object('assignment_id', v_new_assignment_id, 'report_id', p_report_id, 'tracking_number', v_report.tracking_number)
    );
  END IF;

  INSERT INTO public.audit_logs (
    actor_id, actor_role, action, resource_type, resource_id, outcome, after_state
  ) VALUES (
    v_actor, v_actor_role, 'assign_waste_report', 'assignments', v_new_assignment_id::text, 'success',
    jsonb_build_object('report_id', p_report_id, 'team_id', p_team_id, 'worker_id', p_assigned_worker_id)
  );

  RETURN QUERY SELECT v_new_assignment_id, p_report_id, v_new_report_version;
END;
$$;

CREATE OR REPLACE FUNCTION public.sync_staff_operation_tx(
  p_client_operation_id UUID,
  p_device_installation_id TEXT,
  p_operation_type TEXT,
  p_assignment_id UUID,
  p_report_id UUID,
  p_expected_assignment_version INT,
  p_client_timestamp TIMESTAMPTZ,
  p_notes TEXT DEFAULT NULL,
  p_checklist_updates JSONB DEFAULT '[]'::jsonb,
  p_evidence_items JSONB DEFAULT '[]'::jsonb
)
RETURNS TABLE (
  sync_status public.sync_operation_status,
  server_message TEXT,
  assignment_version INT,
  report_status public.report_status,
  server_now TIMESTAMPTZ
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
DECLARE
  v_actor UUID := auth.uid();
  v_actor_role public.app_role;
  v_existing_op RECORD;
  v_assignment RECORD;
  v_report RECORD;
  v_item JSONB;
  v_ev_geom geometry(Point, 4326);
  v_dist_m NUMERIC;
  v_before_count INT;
  v_after_count INT;
  v_missing_req INT;
  v_new_assign_ver INT;
  v_new_report_ver INT;
  v_new_status public.report_status;
  v_is_supervisor_of_team BOOLEAN := false;
  v_event_id UUID := gen_random_uuid();
BEGIN
  IF NOT private.has_any_role(ARRAY['sanitation_worker', 'supervisor']::public.app_role[]) THEN
    RAISE EXCEPTION 'Forbidden: active staff role required' USING ERRCODE = '42501';
  END IF;
  v_actor_role := private.primary_actor_role(v_actor);

  SELECT * INTO v_existing_op
  FROM public.sync_operations so
  WHERE so.user_id = v_actor AND so.client_operation_id = p_client_operation_id;

  IF FOUND THEN
    SELECT a.version, wr.status INTO v_new_assign_ver, v_new_status
    FROM public.assignments a
    JOIN public.waste_reports wr ON wr.id = a.report_id
    WHERE a.id = p_assignment_id;

    RETURN QUERY SELECT
      'duplicate_noop'::public.sync_operation_status,
      COALESCE(v_existing_op.server_message, 'Idempotent replay'),
      v_new_assign_ver,
      v_new_status,
      now();
    RETURN;
  END IF;

  INSERT INTO public.device_registrations (user_id, app_kind, device_installation_id, last_sync_at, last_server_clock_offset_ms)
  VALUES (
    v_actor,
    'staff_app',
    p_device_installation_id,
    now(),
    (EXTRACT(EPOCH FROM (now() - p_client_timestamp)) * 1000)::bigint
  )
  ON CONFLICT (user_id, app_kind, device_installation_id) DO UPDATE
    SET last_sync_at = now(),
        last_server_clock_offset_ms = (EXTRACT(EPOCH FROM (now() - p_client_timestamp)) * 1000)::bigint;

  SELECT * INTO v_assignment FROM public.assignments WHERE id = p_assignment_id FOR UPDATE;
  SELECT * INTO v_report FROM public.waste_reports WHERE id = p_report_id FOR UPDATE;

  IF NOT FOUND OR v_assignment.id IS NULL OR v_assignment.report_id <> p_report_id THEN
    INSERT INTO public.sync_operations (
      user_id, client_operation_id, operation_type, target_table, target_id,
      expected_version, status, server_message, client_timestamp
    ) VALUES (
      v_actor, p_client_operation_id, p_operation_type, 'assignments', p_assignment_id,
      p_expected_assignment_version, 'rejected_stale_assignment', 'Assignment not found', p_client_timestamp
    );
    RETURN QUERY SELECT 'rejected_stale_assignment'::public.sync_operation_status, 'Assignment not found', NULL::INT, NULL::public.report_status, now();
    RETURN;
  END IF;

  IF v_assignment.team_id IS NOT NULL THEN
    SELECT EXISTS (
      SELECT 1 FROM public.team_members tm
      WHERE tm.team_id = v_assignment.team_id
        AND tm.user_id = v_actor
        AND tm.is_active = true
        AND tm.member_role = 'supervisor'
    ) INTO v_is_supervisor_of_team;
  END IF;

  IF v_assignment.is_current = false
     OR v_assignment.status = 'revoked'
     OR (v_assignment.assigned_worker_id IS DISTINCT FROM v_actor AND v_assignment.supervisor_id IS DISTINCT FROM v_actor AND NOT v_is_supervisor_of_team)
  THEN
    INSERT INTO public.sync_operations (
      user_id, client_operation_id, operation_type, target_table, target_id,
      expected_version, status, server_message, client_timestamp
    ) VALUES (
      v_actor, p_client_operation_id, p_operation_type, 'assignments', p_assignment_id,
      p_expected_assignment_version, 'rejected_stale_assignment', 'Assignment was revoked or reassigned', p_client_timestamp
    );
    RETURN QUERY SELECT 'rejected_stale_assignment'::public.sync_operation_status, 'STALE_ASSIGNMENT: Assignment was revoked or reassigned', v_assignment.version, v_report.status, now();
    RETURN;
  END IF;

  IF p_expected_assignment_version IS NOT NULL AND v_assignment.version <> p_expected_assignment_version THEN
    INSERT INTO public.sync_operations (
      user_id, client_operation_id, operation_type, target_table, target_id,
      expected_version, status, server_message, client_timestamp
    ) VALUES (
      v_actor, p_client_operation_id, p_operation_type, 'assignments', p_assignment_id,
      p_expected_assignment_version, 'rejected_conflict', 'VERSION_CONFLICT on assignment', p_client_timestamp
    );
    RETURN QUERY SELECT 'rejected_conflict'::public.sync_operation_status, 'VERSION_CONFLICT: Assignment changed on another device', v_assignment.version, v_report.status, now();
    RETURN;
  END IF;

  IF p_operation_type = 'start_assignment' THEN
    IF v_report.status NOT IN ('assigned', 'rework_required') THEN
      INSERT INTO public.sync_operations (
        user_id, client_operation_id, operation_type, target_table, target_id,
        expected_version, status, server_message, client_timestamp
      ) VALUES (
        v_actor, p_client_operation_id, p_operation_type, 'assignments', p_assignment_id,
        p_expected_assignment_version, 'rejected_conflict', 'Report status cannot start cleanup', p_client_timestamp
      );
      RETURN QUERY SELECT 'rejected_conflict'::public.sync_operation_status, 'INVALID_TRANSITION', v_assignment.version, v_report.status, now();
      RETURN;
    END IF;

    UPDATE public.assignments
    SET status = 'in_progress',
        started_at = COALESCE(started_at, now()),
        version = version + 1
    WHERE id = p_assignment_id
    RETURNING version INTO v_new_assign_ver;

    UPDATE public.waste_reports
    SET status = 'in_progress',
        version = version + 1
    WHERE id = p_report_id
    RETURNING version, status INTO v_new_report_ver, v_new_status;

    INSERT INTO public.report_status_history (
      report_id, from_status, to_status, changed_by, actor_role, reason_code, reason_text, report_version
    ) VALUES (
      p_report_id, v_report.status, 'in_progress', v_actor, v_actor_role, 'STAFF_STARTED', p_notes, v_new_report_ver
    );

    INSERT INTO public.assignment_history (
      assignment_id, report_id, action, actor_id, reason, assignment_version
    ) VALUES (
      p_assignment_id, p_report_id, 'started', v_actor, p_notes, v_new_assign_ver
    );

  ELSIF p_operation_type = 'submit_checklist' THEN
    FOR v_item IN SELECT * FROM jsonb_array_elements(p_checklist_updates)
    LOOP
      UPDATE public.task_checklists
      SET is_completed = (v_item ->> 'isCompleted')::boolean,
          completed_by = CASE WHEN (v_item ->> 'isCompleted')::boolean THEN v_actor ELSE NULL END,
          completed_at = CASE WHEN (v_item ->> 'isCompleted')::boolean THEN now() ELSE NULL END,
          notes = COALESCE(v_item ->> 'notes', notes)
      WHERE id = (v_item ->> 'checklistId')::uuid
        AND assignment_id = p_assignment_id;
    END LOOP;

    UPDATE public.assignments
    SET version = version + 1
    WHERE id = p_assignment_id
    RETURNING version INTO v_new_assign_ver;
    v_new_status := v_report.status;

  ELSIF p_operation_type = 'upload_evidence_meta' THEN
    FOR v_item IN SELECT * FROM jsonb_array_elements(p_evidence_items)
    LOOP
      IF left(COALESCE(v_item ->> 'storagePath', ''), 37) <> (v_actor::text || '/') THEN
        RAISE EXCEPTION 'Invalid evidence storage path prefix for staff actor' USING ERRCODE = '42501';
      END IF;
      IF (v_item -> 'capturedLocation') IS NOT NULL THEN
        v_ev_geom := ST_SetSRID(
          ST_MakePoint(
            (v_item -> 'capturedLocation' ->> 'longitude')::double precision,
            (v_item -> 'capturedLocation' ->> 'latitude')::double precision
          ),
          4326
        );
        v_dist_m := round(ST_Distance(v_ev_geom::geography, v_report.current_location::geography)::numeric, 2);
      ELSE
        v_ev_geom := NULL;
        v_dist_m := NULL;
      END IF;

      INSERT INTO public.task_evidence (
        assignment_id, report_id, submitted_by, evidence_phase, storage_path, mime_type,
        byte_size, sha256_hash, captured_location, captured_accuracy_m, distance_from_report_m,
        is_location_anomalous, device_captured_at, client_action_id, upload_status
      ) VALUES (
        p_assignment_id,
        p_report_id,
        v_actor,
        (v_item ->> 'evidencePhase')::public.evidence_phase_type,
        v_item ->> 'storagePath',
        v_item ->> 'mimeType',
        (v_item ->> 'byteSize')::bigint,
        v_item ->> 'sha256Hash',
        v_ev_geom,
        NULLIF(v_item ->> 'capturedAccuracyM', '')::numeric,
        v_dist_m,
        COALESCE(v_dist_m > 500, false),
        (v_item ->> 'deviceCapturedAt')::timestamptz,
        p_client_operation_id,
        'uploaded'
      )
      ON CONFLICT (storage_path) DO NOTHING;
    END LOOP;

    UPDATE public.assignments
    SET version = version + 1
    WHERE id = p_assignment_id
    RETURNING version INTO v_new_assign_ver;
    v_new_status := v_report.status;

  ELSIF p_operation_type = 'submit_cleanup' THEN
    IF v_report.status <> 'in_progress' THEN
      RAISE EXCEPTION 'INVALID_TRANSITION: cannot submit cleanup from %', v_report.status USING ERRCODE = '40001';
    END IF;

    SELECT count(*) INTO v_before_count
    FROM public.task_evidence te
    WHERE te.assignment_id = p_assignment_id AND te.evidence_phase = 'before';

    SELECT count(*) INTO v_after_count
    FROM public.task_evidence te
    WHERE te.assignment_id = p_assignment_id AND te.evidence_phase IN ('after', 'rework_after');

    SELECT count(*) INTO v_missing_req
    FROM public.task_checklists tc
    WHERE tc.assignment_id = p_assignment_id AND tc.is_required = true AND tc.is_completed = false;

    IF v_before_count < 1 OR v_after_count < 1 OR v_missing_req > 0 THEN
      RAISE EXCEPTION 'Cleanup submission requires before/after evidence and all required checklist steps' USING ERRCODE = '22023';
    END IF;

    UPDATE public.assignments
    SET status = 'completed_pending_review',
        submitted_at = now(),
        version = version + 1
    WHERE id = p_assignment_id
    RETURNING version INTO v_new_assign_ver;

    UPDATE public.waste_reports
    SET status = 'cleanup_submitted',
        version = version + 1
    WHERE id = p_report_id
    RETURNING version INTO v_new_report_ver;

    INSERT INTO public.report_status_history (
      report_id, from_status, to_status, changed_by, actor_role, reason_code, reason_text, report_version
    ) VALUES (
      p_report_id, 'in_progress', 'cleanup_submitted', v_actor, v_actor_role, 'CLEANUP_SUBMITTED', p_notes, v_new_report_ver
    );

    UPDATE public.waste_reports
    SET status = 'awaiting_verification',
        version = version + 1
    WHERE id = p_report_id
    RETURNING version, status INTO v_new_report_ver, v_new_status;

    INSERT INTO public.report_status_history (
      report_id, from_status, to_status, changed_by, actor_role, reason_code, reason_text, report_version
    ) VALUES (
      p_report_id, 'cleanup_submitted', 'awaiting_verification', v_actor, v_actor_role, 'QUEUED_FOR_VERIFICATION', 'Evidence validated for supervisor review', v_new_report_ver
    );

    INSERT INTO public.cleanup_verifications (
      assignment_id, report_id, submitted_by, submission_notes, decision
    ) VALUES (
      p_assignment_id, p_report_id, v_actor, p_notes, 'pending'
    );

    INSERT INTO public.assignment_history (
      assignment_id, report_id, action, actor_id, reason, assignment_version
    ) VALUES (
      p_assignment_id, p_report_id, 'completed_submitted', v_actor, p_notes, v_new_assign_ver
    );

    IF v_assignment.supervisor_id IS NOT NULL THEN
      INSERT INTO public.notification_outbox (
        event_id, dedupe_key, recipient_id, channel, template_key, payload
      ) VALUES (
        v_event_id,
        'awaiting_verification:' || p_assignment_id::text || ':' || v_new_report_ver::text,
        v_assignment.supervisor_id,
        'in_app',
        'cleanup.awaiting_verification',
        jsonb_build_object('report_id', p_report_id, 'tracking_number', v_report.tracking_number)
      );
    END IF;
  ELSE
    RAISE EXCEPTION 'Unsupported sync operation type %', p_operation_type USING ERRCODE = '22023';
  END IF;

  INSERT INTO public.sync_operations (
    user_id, client_operation_id, operation_type, target_table, target_id,
    expected_version, status, server_message, client_timestamp
  ) VALUES (
    v_actor, p_client_operation_id, p_operation_type, 'assignments', p_assignment_id,
    p_expected_assignment_version, 'accepted', 'Operation accepted', p_client_timestamp
  );

  RETURN QUERY SELECT 'accepted'::public.sync_operation_status, 'Operation accepted', v_new_assign_ver, v_new_status, now();
END;
$$;

-- Sanitized Public Map RPC: NEVER returns citizen PII, phone, email, or private media.
CREATE OR REPLACE FUNCTION public.get_public_nearby_approved_reports(
  p_lat DOUBLE PRECISION,
  p_lng DOUBLE PRECISION,
  p_radius_m DOUBLE PRECISION DEFAULT 2000
)
RETURNS TABLE (
  report_id UUID,
  tracking_prefix TEXT,
  category_code TEXT,
  category_name_en TEXT,
  category_name_te TEXT,
  status public.report_status,
  approx_lat DOUBLE PRECISION,
  approx_lng DOUBLE PRECISION,
  ward_name_en TEXT,
  geography_confirmed BOOLEAN,
  submitted_date DATE
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
  SELECT
    wr.id AS report_id,
    left(wr.tracking_number, 12) || '***' AS tracking_prefix,
    wc.code AS category_code,
    wc.name_en AS category_name_en,
    wc.name_te AS category_name_te,
    wr.status,
    round(ST_Y(wr.current_location)::numeric, 3)::double precision AS approx_lat,
    round(ST_X(wr.current_location)::numeric, 3)::double precision AS approx_lng,
    w.ward_name_en,
    wr.geography_confirmed,
    (wr.submitted_at AT TIME ZONE 'Asia/Kolkata')::date AS submitted_date
  FROM public.waste_reports wr
  JOIN public.waste_categories wc ON wc.id = wr.category_id
  LEFT JOIN public.wards w ON w.id = wr.ward_id
  WHERE wr.soft_deleted_at IS NULL
    AND wr.status IN ('verified', 'assigned', 'in_progress', 'cleanup_submitted', 'awaiting_verification', 'resolved')
    AND ST_DWithin(
      wr.current_location::geography,
      ST_SetSRID(ST_MakePoint(p_lng, p_lat), 4326)::geography,
      LEAST(GREATEST(p_radius_m, 100), 10000)
    )
  ORDER BY wr.submitted_at DESC
  LIMIT 200;
$$;

CREATE OR REPLACE FUNCTION public.get_ward_complaint_summary(
  p_from TIMESTAMPTZ DEFAULT (now() - interval '30 days'),
  p_to TIMESTAMPTZ DEFAULT now()
)
RETURNS TABLE (
  ward_id UUID,
  ward_code TEXT,
  ward_name_en TEXT,
  boundary_status public.boundary_status_type,
  is_authoritative BOOLEAN,
  total_reports BIGINT,
  open_backlog BIGINT,
  overdue_reports BIGINT,
  resolved_reports BIGINT,
  data_freshness_at TIMESTAMPTZ
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
  SELECT
    w.id AS ward_id,
    w.ward_code,
    w.ward_name_en,
    w.boundary_status,
    w.is_authoritative,
    count(wr.id) AS total_reports,
    count(wr.id) FILTER (WHERE wr.status NOT IN ('resolved', 'rejected', 'duplicate')) AS open_backlog,
    count(wr.id) FILTER (WHERE wr.status NOT IN ('resolved', 'rejected', 'duplicate') AND wr.sla_due_at IS NOT NULL AND now() > wr.sla_due_at) AS overdue_reports,
    count(wr.id) FILTER (WHERE wr.status = 'resolved') AS resolved_reports,
    now() AS data_freshness_at
  FROM public.wards w
  LEFT JOIN public.waste_reports wr
    ON wr.ward_id = w.id
    AND wr.soft_deleted_at IS NULL
    AND wr.submitted_at BETWEEN p_from AND p_to
  WHERE w.is_active = true
    AND private.can_access_ward(w.id)
  GROUP BY w.id, w.ward_code, w.ward_name_en, w.boundary_status, w.is_authoritative
  ORDER BY w.ward_code ASC;
$$;

CREATE OR REPLACE FUNCTION public.get_repeat_location_hotspots(
  p_radius_m DOUBLE PRECISION DEFAULT 50,
  p_min_count INT DEFAULT 3,
  p_days INT DEFAULT 30
)
RETURNS TABLE (
  cluster_id INT,
  report_count BIGINT,
  center_lat DOUBLE PRECISION,
  center_lng DOUBLE PRECISION,
  ward_id UUID
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
  WITH scoped AS (
    SELECT wr.id, wr.current_location, wr.ward_id
    FROM public.waste_reports wr
    WHERE wr.soft_deleted_at IS NULL
      AND wr.status NOT IN ('rejected', 'duplicate')
      AND wr.submitted_at >= now() - make_interval(days => p_days)
      AND (private.has_citywide_ops_role() OR private.can_access_ward(wr.ward_id))
  ),
  clustered AS (
    SELECT
      s.*,
      ST_ClusterDBSCAN(ST_Transform(s.current_location, 3857), eps := p_radius_m, minpoints := p_min_count) OVER () AS cid
    FROM scoped s
  )
  SELECT
    c.cid AS cluster_id,
    count(*) AS report_count,
    ST_Y(ST_Centroid(ST_Collect(c.current_location))) AS center_lat,
    ST_X(ST_Centroid(ST_Collect(c.current_location))) AS center_lng,
    (array_agg(c.ward_id))[1] AS ward_id
  FROM clustered c
  WHERE c.cid IS NOT NULL
  GROUP BY c.cid
  ORDER BY report_count DESC;
$$;

CREATE OR REPLACE FUNCTION public.get_operational_kpis(
  p_from TIMESTAMPTZ DEFAULT (now() - interval '30 days'),
  p_to TIMESTAMPTZ DEFAULT now(),
  p_ward_id UUID DEFAULT NULL
)
RETURNS TABLE (
  total_reports BIGINT,
  verified_reports BIGINT,
  resolved_reports BIGINT,
  resolution_rate NUMERIC,
  median_resolution_minutes NUMERIC,
  p90_resolution_minutes NUMERIC,
  overdue_reports BIGINT,
  reopened_rate NUMERIC,
  rework_rate NUMERIC,
  median_assignment_to_start_minutes NUMERIC,
  median_completion_to_verification_minutes NUMERIC,
  window_start TIMESTAMPTZ,
  window_end TIMESTAMPTZ,
  data_freshness_at TIMESTAMPTZ
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
BEGIN
  IF NOT private.has_any_role(ARRAY['super_admin', 'commissioner', 'sanitation_officer', 'ward_officer', 'supervisor']::public.app_role[]) THEN
    RAISE EXCEPTION 'Forbidden: insufficient role for operational KPIs' USING ERRCODE = '42501';
  END IF;

  IF p_ward_id IS NOT NULL AND NOT private.can_access_ward(p_ward_id) THEN
    RAISE EXCEPTION 'Forbidden: cross-ward KPI access denied' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  WITH scoped AS (
    SELECT wr.*
    FROM public.waste_reports wr
    WHERE wr.soft_deleted_at IS NULL
      AND wr.submitted_at BETWEEN p_from AND p_to
      AND (p_ward_id IS NULL OR wr.ward_id = p_ward_id)
      AND (private.has_citywide_ops_role() OR private.can_access_ward(wr.ward_id))
  ),
  assign_metrics AS (
    SELECT percentile_cont(0.5) WITHIN GROUP (ORDER BY EXTRACT(EPOCH FROM (a.started_at - wr.assigned_at)) / 60.0) AS med_start_m
    FROM public.assignments a
    JOIN scoped wr ON wr.id = a.report_id
    WHERE a.started_at IS NOT NULL AND wr.assigned_at IS NOT NULL
  ),
  verif_metrics AS (
    SELECT percentile_cont(0.5) WITHIN GROUP (ORDER BY EXTRACT(EPOCH FROM (cv.verified_at - cv.submitted_at)) / 60.0) AS med_verif_m
    FROM public.cleanup_verifications cv
    JOIN scoped wr ON wr.id = cv.report_id
    WHERE cv.verified_at IS NOT NULL
  )
  SELECT
    count(*) AS total_reports,
    count(*) FILTER (WHERE status NOT IN ('submitted', 'under_review', 'rejected', 'duplicate')) AS verified_reports,
    count(*) FILTER (WHERE status = 'resolved') AS resolved_reports,
    CASE
      WHEN count(*) FILTER (WHERE status NOT IN ('submitted', 'under_review', 'rejected', 'duplicate')) = 0 THEN NULL
      ELSE round(
        (count(*) FILTER (WHERE status = 'resolved'))::numeric
        / (count(*) FILTER (WHERE status NOT IN ('submitted', 'under_review', 'rejected', 'duplicate')))::numeric,
        4
      )
    END AS resolution_rate,
    round((percentile_cont(0.5) WITHIN GROUP (ORDER BY EXTRACT(EPOCH FROM (resolved_at - submitted_at)) / 60.0) FILTER (WHERE resolved_at IS NOT NULL))::numeric, 2),
    round((percentile_cont(0.9) WITHIN GROUP (ORDER BY EXTRACT(EPOCH FROM (resolved_at - submitted_at)) / 60.0) FILTER (WHERE resolved_at IS NOT NULL))::numeric, 2),
    count(*) FILTER (WHERE status NOT IN ('resolved', 'rejected', 'duplicate') AND sla_due_at IS NOT NULL AND now() > sla_due_at),
    CASE
      WHEN count(*) FILTER (WHERE status = 'resolved' OR reopen_count > 0) = 0 THEN NULL
      ELSE round((count(*) FILTER (WHERE reopen_count > 0))::numeric / (count(*) FILTER (WHERE status = 'resolved' OR reopen_count > 0))::numeric, 4)
    END AS reopened_rate,
    CASE
      WHEN count(*) FILTER (WHERE status IN ('awaiting_verification', 'rework_required', 'resolved') OR rework_count > 0) = 0 THEN NULL
      ELSE round((count(*) FILTER (WHERE rework_count > 0))::numeric / (count(*) FILTER (WHERE status IN ('awaiting_verification', 'rework_required', 'resolved') OR rework_count > 0))::numeric, 4)
    END AS rework_rate,
    round((SELECT med_start_m FROM assign_metrics)::numeric, 2),
    round((SELECT med_verif_m FROM verif_metrics)::numeric, 2),
    p_from,
    p_to,
    now()
  FROM scoped;
END;
$$;
