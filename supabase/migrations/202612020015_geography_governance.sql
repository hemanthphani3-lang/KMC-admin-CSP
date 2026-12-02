-- Phase F Migration 0015: Municipal Geography Governance, 66-Ward Register Fields,
-- Source Provenance, Immutable Approval Audit Trail, Geometry QA & Rollback RPCs.

SET search_path = public, extensions, pg_temp;

-- 1. Granular verification lifecycle enum
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'boundary_verification_status') THEN
    CREATE TYPE public.boundary_verification_status AS ENUM (
      'not_started',
      'researching',
      'draft',
      'needs_review',
      'verified_against_source',
      'municipally_approved',
      'rejected',
      'superseded'
    );
  END IF;
END$$;

-- 2. Authoritative / research source registry
CREATE TABLE IF NOT EXISTS public.geography_sources (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  source_name TEXT NOT NULL CHECK (char_length(trim(source_name)) BETWEEN 3 AND 250),
  publishing_authority TEXT NOT NULL CHECK (char_length(trim(publishing_authority)) BETWEEN 2 AND 200),
  source_type TEXT NOT NULL CHECK (
    source_type IN (
      'gazette_notification',
      'kmc_publication',
      'cdma_portal',
      'apsec_notification',
      'survey_map',
      'supporting_reference',
      'manual_digitization'
    )
  ),
  source_url TEXT,
  publication_date DATE,
  downloaded_at TIMESTAMPTZ,
  document_version TEXT,
  file_hash TEXT CHECK (file_hash IS NULL OR file_hash ~ '^[a-fA-F0-9]{64}$'),
  is_official BOOLEAN NOT NULL DEFAULT false,
  limitations TEXT,
  notes TEXT,
  created_by UUID REFERENCES public.profiles(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

DROP TRIGGER IF EXISTS trg_geography_sources_updated_at ON public.geography_sources;
CREATE TRIGGER trg_geography_sources_updated_at
  BEFORE UPDATE ON public.geography_sources
  FOR EACH ROW EXECUTE FUNCTION private.set_updated_at();

-- 3. Extend wards safely with 66-ward register metadata & governance verification state
ALTER TABLE public.wards
  ADD COLUMN IF NOT EXISTS ward_number INT,
  ADD COLUMN IF NOT EXISTS official_name TEXT,
  ADD COLUMN IF NOT EXISTS description TEXT,
  ADD COLUMN IF NOT EXISTS north_boundary TEXT,
  ADD COLUMN IF NOT EXISTS south_boundary TEXT,
  ADD COLUMN IF NOT EXISTS east_boundary TEXT,
  ADD COLUMN IF NOT EXISTS west_boundary TEXT,
  ADD COLUMN IF NOT EXISTS delimitation_version TEXT,
  ADD COLUMN IF NOT EXISTS source_id UUID REFERENCES public.geography_sources(id),
  ADD COLUMN IF NOT EXISTS verification_status public.boundary_verification_status NOT NULL DEFAULT 'not_started';

ALTER TABLE public.wards DROP CONSTRAINT IF EXISTS chk_wards_ward_number_positive;
ALTER TABLE public.wards
  ADD CONSTRAINT chk_wards_ward_number_positive CHECK (ward_number IS NULL OR ward_number >= 1);

CREATE UNIQUE INDEX IF NOT EXISTS idx_wards_ward_number_unique
  ON public.wards (ward_number)
  WHERE ward_number IS NOT NULL;

UPDATE public.wards
SET verification_status = 'municipally_approved'::public.boundary_verification_status
WHERE is_authoritative = true
  AND boundary_status = 'verified_official'::public.boundary_status_type
  AND boundary_geom IS NOT NULL
  AND verification_status = 'not_started'::public.boundary_verification_status;

ALTER TABLE public.wards DROP CONSTRAINT IF EXISTS chk_wards_authoritative_consistency;
ALTER TABLE public.wards
  ADD CONSTRAINT chk_wards_authoritative_consistency CHECK (
    (is_authoritative = false)
    OR (
      boundary_status = 'verified_official'
      AND verification_status = 'municipally_approved'
      AND boundary_geom IS NOT NULL
    )
  );

-- 4. Extend ward_boundary_versions with provenance, digitization metadata, QA report & approvals
ALTER TABLE public.ward_boundary_versions
  ADD COLUMN IF NOT EXISTS source_id UUID REFERENCES public.geography_sources(id),
  ADD COLUMN IF NOT EXISTS source_type TEXT NOT NULL DEFAULT 'supporting_reference',
  ADD COLUMN IF NOT EXISTS source_document TEXT,
  ADD COLUMN IF NOT EXISTS source_url TEXT,
  ADD COLUMN IF NOT EXISTS source_date DATE,
  ADD COLUMN IF NOT EXISTS source_version TEXT,
  ADD COLUMN IF NOT EXISTS digitization_method TEXT,
  ADD COLUMN IF NOT EXISTS digitized_by UUID REFERENCES public.profiles(id),
  ADD COLUMN IF NOT EXISTS digitized_at TIMESTAMPTZ DEFAULT now(),
  ADD COLUMN IF NOT EXISTS positional_accuracy TEXT,
  ADD COLUMN IF NOT EXISTS positional_accuracy_m NUMERIC(8,2),
  ADD COLUMN IF NOT EXISTS confidence_level TEXT,
  ADD COLUMN IF NOT EXISTS verification_status public.boundary_verification_status NOT NULL DEFAULT 'draft',
  ADD COLUMN IF NOT EXISTS is_authoritative BOOLEAN NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS validation_report JSONB NOT NULL DEFAULT '{}'::jsonb,
  ADD COLUMN IF NOT EXISTS reviewed_by UUID REFERENCES public.profiles(id),
  ADD COLUMN IF NOT EXISTS reviewed_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS approved_by UUID REFERENCES public.profiles(id),
  ADD COLUMN IF NOT EXISTS approved_at TIMESTAMPTZ;

UPDATE public.ward_boundary_versions
SET verification_status = 'municipally_approved'::public.boundary_verification_status
WHERE is_authoritative = true
  AND boundary_status = 'verified_official'::public.boundary_status_type
  AND verification_status = 'draft'::public.boundary_verification_status;

ALTER TABLE public.ward_boundary_versions DROP CONSTRAINT IF EXISTS chk_wbv_authoritative_approved;
ALTER TABLE public.ward_boundary_versions
  ADD CONSTRAINT chk_wbv_authoritative_approved CHECK (
    (is_authoritative = false)
    OR (verification_status = 'municipally_approved' AND boundary_status = 'verified_official')
  );

-- 5. Immutable append-only approval & governance transition log
CREATE TABLE IF NOT EXISTS public.geography_approvals (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  ward_boundary_version_id UUID NOT NULL REFERENCES public.ward_boundary_versions(id) ON DELETE CASCADE,
  ward_id UUID NOT NULL REFERENCES public.wards(id) ON DELETE CASCADE,
  action TEXT NOT NULL CHECK (
    action IN (
      'submitted_draft',
      'submitted_for_review',
      'verified_against_source',
      'approved_official',
      'rejected',
      'rolled_back',
      'superseded'
    )
  ),
  previous_status public.boundary_verification_status,
  new_status public.boundary_verification_status NOT NULL,
  reviewer_id UUID REFERENCES public.profiles(id),
  reviewer_role public.app_role,
  notes TEXT,
  validation_snapshot JSONB,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_geography_approvals_ward_created
  ON public.geography_approvals (ward_id, created_at DESC);

DROP TRIGGER IF EXISTS trg_geography_approvals_immutable ON public.geography_approvals;
CREATE TRIGGER trg_geography_approvals_immutable
  BEFORE UPDATE OR DELETE ON public.geography_approvals
  FOR EACH ROW EXECUTE FUNCTION private.prevent_append_only_mutation();

-- 6. RLS & least-privilege grants
ALTER TABLE public.geography_sources ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.geography_approvals ENABLE ROW LEVEL SECURITY;

GRANT SELECT ON public.geography_sources, public.geography_approvals TO authenticated;
GRANT INSERT, UPDATE, DELETE ON public.geography_sources TO authenticated;

DROP POLICY IF EXISTS "geography_sources_select_auth" ON public.geography_sources;
CREATE POLICY "geography_sources_select_auth"
  ON public.geography_sources FOR SELECT TO authenticated
  USING (private.is_active_user() OR private.has_citywide_ops_role());

DROP POLICY IF EXISTS "geography_sources_manage_admins" ON public.geography_sources;
CREATE POLICY "geography_sources_manage_admins"
  ON public.geography_sources FOR ALL TO authenticated
  USING (private.has_any_role(ARRAY['super_admin', 'commissioner']::public.app_role[]))
  WITH CHECK (private.has_any_role(ARRAY['super_admin', 'commissioner']::public.app_role[]));

DROP POLICY IF EXISTS "geography_approvals_select_ops" ON public.geography_approvals;
CREATE POLICY "geography_approvals_select_ops"
  ON public.geography_approvals FOR SELECT TO authenticated
  USING (
    private.has_any_role(
      ARRAY['super_admin', 'commissioner', 'sanitation_officer', 'ward_officer', 'supervisor']::public.app_role[]
    )
  );

-- 7. Update lookup_ward_for_point to enforce municipally_approved + authoritative confirmation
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
    (
      w.is_authoritative = true
      AND w.boundary_status = 'verified_official'
      AND w.verification_status = 'municipally_approved'
    ) AS geography_confirmed,
    false AS out_of_jurisdiction
  FROM public.wards w
  WHERE w.is_active = true
    AND w.boundary_geom IS NOT NULL
    AND ST_Contains(w.boundary_geom, v_point)
  ORDER BY
    (
      w.is_authoritative = true
      AND w.boundary_status = 'verified_official'
      AND w.verification_status = 'municipally_approved'
    ) DESC,
    COALESCE(w.ward_number, 999) ASC,
    w.ward_code ASC
  LIMIT 1;

  IF NOT FOUND THEN
    RETURN QUERY SELECT NULL::UUID, NULL::TEXT, NULL::TEXT, false, true;
  END IF;
END;
$$;

-- 8. Update get_gis_ward_geojson to expose governance state & missing-geometry flags
DROP FUNCTION IF EXISTS public.get_gis_ward_geojson();
CREATE FUNCTION public.get_gis_ward_geojson()
RETURNS TABLE (
  ward_id UUID,
  ward_code TEXT,
  ward_number INT,
  ward_name_en TEXT,
  official_name TEXT,
  description TEXT,
  boundary_status public.boundary_status_type,
  verification_status public.boundary_verification_status,
  is_authoritative BOOLEAN,
  geography_source TEXT,
  active_boundary_version_id UUID,
  missing_geometry BOOLEAN,
  boundary_geojson JSONB,
  centroid_lat DOUBLE PRECISION,
  centroid_lng DOUBLE PRECISION
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Forbidden: authentication required' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT
    w.id AS ward_id,
    w.ward_code,
    w.ward_number,
    w.ward_name_en,
    w.official_name,
    w.description,
    w.boundary_status,
    w.verification_status,
    w.is_authoritative,
    w.geography_source,
    w.active_boundary_version_id,
    (w.boundary_geom IS NULL) AS missing_geometry,
    CASE WHEN w.boundary_geom IS NOT NULL THEN ST_AsGeoJSON(w.boundary_geom)::JSONB ELSE NULL END AS boundary_geojson,
    CASE WHEN w.centroid_geom IS NOT NULL THEN ST_Y(w.centroid_geom) ELSE NULL END AS centroid_lat,
    CASE WHEN w.centroid_geom IS NOT NULL THEN ST_X(w.centroid_geom) ELSE NULL END AS centroid_lng
  FROM public.wards w
  WHERE w.is_active = true
  ORDER BY COALESCE(w.ward_number, 999) ASC, w.ward_code ASC;
END;
$$;

-- 9. Submit candidate ward boundary version with PostGIS validation (never auto-approves)
CREATE OR REPLACE FUNCTION public.submit_candidate_ward_boundary(
  p_ward_id UUID,
  p_geojson JSONB,
  p_source_type TEXT DEFAULT 'manual_digitization',
  p_source_document TEXT DEFAULT NULL,
  p_source_url TEXT DEFAULT NULL,
  p_source_date DATE DEFAULT NULL,
  p_digitization_method TEXT DEFAULT 'manual_polygon_upload',
  p_positional_accuracy_m NUMERIC DEFAULT NULL,
  p_confidence_level TEXT DEFAULT 'low',
  p_notes TEXT DEFAULT NULL,
  p_source_id UUID DEFAULT NULL,
  p_submit_for_review BOOLEAN DEFAULT false
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
DECLARE
  v_actor UUID := auth.uid();
  v_role public.app_role;
  v_raw_geom geometry;
  v_multi geometry(MultiPolygon, 4326);
  v_centroid geometry(Point, 4326);
  v_area_m2 NUMERIC;
  v_next_version INT;
  v_version_id UUID;
  v_overlaps JSONB := '[]'::jsonb;
  v_qa_report JSONB;
  v_target_status public.boundary_verification_status;
BEGIN
  IF NOT private.is_active_user() THEN
    RAISE EXCEPTION 'Forbidden: active authenticated user required' USING ERRCODE = '42501';
  END IF;

  IF NOT private.has_any_role(ARRAY['super_admin', 'commissioner', 'sanitation_officer']::public.app_role[]) THEN
    RAISE EXCEPTION 'Forbidden: geography editing requires commissioner, super_admin, or sanitation_officer role' USING ERRCODE = '42501';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.wards WHERE id = p_ward_id) THEN
    RAISE EXCEPTION 'Ward % not found', p_ward_id USING ERRCODE = 'P0002';
  END IF;

  IF p_geojson IS NULL THEN
    RAISE EXCEPTION 'GeoJSON geometry payload is required' USING ERRCODE = '22023';
  END IF;

  v_raw_geom := ST_SetSRID(ST_GeomFromGeoJSON(p_geojson::text), 4326);
  IF v_raw_geom IS NULL OR ST_IsEmpty(v_raw_geom) THEN
    RAISE EXCEPTION 'Geometry must not be empty' USING ERRCODE = '22023';
  END IF;

  IF GeometryType(v_raw_geom) NOT IN ('POLYGON', 'MULTIPOLYGON') THEN
    RAISE EXCEPTION 'Geometry must be Polygon or MultiPolygon, got %', GeometryType(v_raw_geom) USING ERRCODE = '22023';
  END IF;

  IF NOT ST_IsValid(v_raw_geom) THEN
    RAISE EXCEPTION 'Invalid geometry: %', ST_IsValidReason(v_raw_geom) USING ERRCODE = '22023';
  END IF;

  -- Kakinada plausibility extent check (WGS84) & maximum single-ward area guard
  IF ST_XMin(v_raw_geom) < 82.10 OR ST_XMax(v_raw_geom) > 82.40 OR ST_YMin(v_raw_geom) < 16.85 OR ST_YMax(v_raw_geom) > 17.12 THEN
    RAISE EXCEPTION 'Geometry falls outside plausible Kakinada Municipal Corporation extent' USING ERRCODE = '22023';
  END IF;

  v_multi := ST_Multi(v_raw_geom)::geometry(MultiPolygon, 4326);
  v_centroid := ST_PointOnSurface(v_multi)::geometry(Point, 4326);
  v_area_m2 := ST_Area(v_multi::geography);

  IF v_area_m2 > 150000000 THEN
    RAISE EXCEPTION 'Ward polygon area (% km2) exceeds maximum ward plausibility cap', round((v_area_m2 / 1000000.0)::numeric, 2) USING ERRCODE = '22023';
  END IF;

  -- Record overlaps with other currently active or candidate polygons (reported, not hidden)
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'other_ward_id', ow.id,
        'other_ward_code', ow.ward_code,
        'overlap_area_m2', round(ST_Area(ST_Intersection(ow.boundary_geom, v_multi)::geography)::numeric, 2)
      )
    ),
    '[]'::jsonb
  )
  INTO v_overlaps
  FROM public.wards ow
  WHERE ow.id <> p_ward_id
    AND ow.boundary_geom IS NOT NULL
    AND ST_Intersects(ow.boundary_geom, v_multi)
    AND ST_Area(ST_Intersection(ow.boundary_geom, v_multi)::geography) > 100.0;

  v_qa_report := jsonb_build_object(
    'is_valid', true,
    'srid', 4326,
    'area_m2', round(v_area_m2, 2),
    'overlap_warnings', v_overlaps,
    'checked_at', now()
  );

  SELECT COALESCE(MAX(version_number), 0) + 1
  INTO v_next_version
  FROM public.ward_boundary_versions
  WHERE ward_id = p_ward_id;

  v_target_status := CASE WHEN p_submit_for_review THEN 'needs_review'::public.boundary_verification_status ELSE 'draft'::public.boundary_verification_status END;

  INSERT INTO public.ward_boundary_versions (
    ward_id, version_number, boundary_geom, geography_source, source_reference,
    boundary_status, imported_by, source_id, source_type, source_document, source_url,
    source_date, digitization_method, digitized_by, digitized_at, positional_accuracy_m,
    confidence_level, verification_status, is_authoritative, notes, validation_report
  ) VALUES (
    p_ward_id, v_next_version, v_multi, COALESCE(p_source_document, p_source_type, 'manual_digitization'), p_source_url,
    CASE WHEN p_submit_for_review THEN 'pending_verification'::public.boundary_status_type ELSE 'unconfirmed'::public.boundary_status_type END,
    v_actor, p_source_id, COALESCE(p_source_type, 'manual_digitization'), p_source_document, p_source_url,
    p_source_date, p_digitization_method, v_actor, now(), p_positional_accuracy_m,
    p_confidence_level, v_target_status, false, p_notes, v_qa_report
  )
  RETURNING id INTO v_version_id;

  -- Surface draft geometry for map inspection WITHOUT marking authoritative!
  UPDATE public.wards
  SET boundary_geom = CASE WHEN is_authoritative = false THEN v_multi ELSE boundary_geom END,
      centroid_geom = CASE WHEN is_authoritative = false THEN v_centroid ELSE centroid_geom END,
      verification_status = CASE WHEN is_authoritative = false THEN v_target_status ELSE verification_status END,
      boundary_status = CASE
        WHEN is_authoritative = false AND p_submit_for_review THEN 'pending_verification'::public.boundary_status_type
        WHEN is_authoritative = false THEN 'unconfirmed'::public.boundary_status_type
        ELSE boundary_status
      END
  WHERE id = p_ward_id;

  v_role := private.primary_actor_role(v_actor);

  INSERT INTO public.geography_approvals (
    ward_boundary_version_id, ward_id, action, previous_status, new_status,
    reviewer_id, reviewer_role, notes, validation_snapshot
  ) VALUES (
    v_version_id, p_ward_id,
    CASE WHEN p_submit_for_review THEN 'submitted_for_review' ELSE 'submitted_draft' END,
    NULL, v_target_status, v_actor, v_role, p_notes, v_qa_report
  );

  INSERT INTO public.audit_logs (
    actor_id, actor_role, action, resource_type, resource_id, outcome, metadata
  ) VALUES (
    v_actor, v_role, 'geography_candidate_submitted', 'ward_boundary_versions', v_version_id::text, 'success',
    jsonb_build_object('ward_id', p_ward_id, 'version_number', v_next_version, 'status', v_target_status, 'qa', v_qa_report)
  );

  RETURN jsonb_build_object(
    'version_id', v_version_id,
    'version_number', v_next_version,
    'verification_status', v_target_status,
    'validation_report', v_qa_report
  );
END;
$$;

-- 10. Review / Verify / Municipally Approve / Reject / Rollback governance RPC
CREATE OR REPLACE FUNCTION public.review_ward_boundary_version(
  p_version_id UUID,
  p_action TEXT,
  p_notes TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
DECLARE
  v_actor UUID := auth.uid();
  v_role public.app_role;
  v_ver public.ward_boundary_versions%ROWTYPE;
  v_new_ver_status public.boundary_verification_status;
  v_new_boundary_status public.boundary_status_type;
  v_make_authoritative BOOLEAN := false;
BEGIN
  IF NOT private.is_active_user() THEN
    RAISE EXCEPTION 'Forbidden: active authenticated user required' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_ver
  FROM public.ward_boundary_versions
  WHERE id = p_version_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Boundary version % not found', p_version_id USING ERRCODE = 'P0002';
  END IF;

  v_role := private.primary_actor_role(v_actor);

  IF p_action IN ('approved_official', 'rolled_back') THEN
    IF NOT private.has_any_role(ARRAY['super_admin', 'commissioner']::public.app_role[]) THEN
      RAISE EXCEPTION 'Forbidden: municipal boundary approval or rollback requires commissioner or super_admin role' USING ERRCODE = '42501';
    END IF;
  ELSIF p_action IN ('submitted_for_review', 'verified_against_source', 'rejected') THEN
    IF NOT private.has_any_role(ARRAY['super_admin', 'commissioner', 'sanitation_officer']::public.app_role[]) THEN
      RAISE EXCEPTION 'Forbidden: review action requires sanitation_officer, commissioner, or super_admin role' USING ERRCODE = '42501';
    END IF;
  ELSE
    RAISE EXCEPTION 'Unsupported geography review action: %', p_action USING ERRCODE = '22023';
  END IF;

  IF p_action = 'submitted_for_review' THEN
    v_new_ver_status := 'needs_review';
    v_new_boundary_status := 'pending_verification';
  ELSIF p_action = 'verified_against_source' THEN
    v_new_ver_status := 'verified_against_source';
    v_new_boundary_status := 'pending_verification';
  ELSIF p_action = 'approved_official' OR p_action = 'rolled_back' THEN
    IF NOT ST_IsValid(v_ver.boundary_geom) OR ST_IsEmpty(v_ver.boundary_geom) THEN
      RAISE EXCEPTION 'Cannot approve invalid or empty boundary geometry' USING ERRCODE = '22023';
    END IF;
    v_new_ver_status := 'municipally_approved';
    v_new_boundary_status := 'verified_official';
    v_make_authoritative := true;
  ELSIF p_action = 'rejected' THEN
    IF char_length(trim(COALESCE(p_notes, ''))) < 5 THEN
      RAISE EXCEPTION 'Rejection requires explanatory notes (at least 5 characters)' USING ERRCODE = '22023';
    END IF;
    v_new_ver_status := 'rejected';
    v_new_boundary_status := 'unconfirmed';
  END IF;

  IF v_make_authoritative THEN
    -- Demote prior active/approved version for the same ward to superseded
    UPDATE public.ward_boundary_versions
    SET verification_status = 'superseded',
        boundary_status = 'unconfirmed',
        is_authoritative = false
    WHERE ward_id = v_ver.ward_id
      AND id <> v_ver.id
      AND (is_authoritative = true OR verification_status = 'municipally_approved');
  END IF;

  UPDATE public.ward_boundary_versions
  SET verification_status = v_new_ver_status,
      boundary_status = v_new_boundary_status,
      is_authoritative = v_make_authoritative,
      reviewed_by = CASE WHEN p_action IN ('verified_against_source', 'rejected') THEN v_actor ELSE reviewed_by END,
      reviewed_at = CASE WHEN p_action IN ('verified_against_source', 'rejected') THEN now() ELSE reviewed_at END,
      approved_by = CASE WHEN v_make_authoritative THEN v_actor ELSE approved_by END,
      approved_at = CASE WHEN v_make_authoritative THEN now() ELSE approved_at END,
      verified_by = CASE WHEN v_make_authoritative THEN v_actor ELSE verified_by END,
      verified_at = CASE WHEN v_make_authoritative THEN now() ELSE verified_at END
  WHERE id = v_ver.id;

  IF v_make_authoritative THEN
    UPDATE public.wards
    SET boundary_geom = v_ver.boundary_geom,
        centroid_geom = ST_PointOnSurface(v_ver.boundary_geom)::geometry(Point, 4326),
        boundary_status = 'verified_official',
        verification_status = 'municipally_approved',
        is_authoritative = true,
        active_boundary_version_id = v_ver.id,
        geography_source = COALESCE(v_ver.source_document, v_ver.geography_source)
    WHERE id = v_ver.ward_id;
  ELSIF p_action IN ('submitted_for_review', 'verified_against_source') THEN
    UPDATE public.wards
    SET verification_status = CASE WHEN is_authoritative = false THEN v_new_ver_status ELSE verification_status END,
        boundary_status = CASE WHEN is_authoritative = false THEN v_new_boundary_status ELSE boundary_status END
    WHERE id = v_ver.ward_id;
  ELSIF p_action = 'rejected' THEN
    UPDATE public.wards
    SET boundary_geom = CASE WHEN is_authoritative = false THEN NULL ELSE boundary_geom END,
        centroid_geom = CASE WHEN is_authoritative = false THEN NULL ELSE centroid_geom END,
        verification_status = CASE WHEN is_authoritative = false THEN 'rejected'::public.boundary_verification_status ELSE verification_status END,
        boundary_status = CASE WHEN is_authoritative = false THEN 'unconfirmed'::public.boundary_status_type ELSE boundary_status END
    WHERE id = v_ver.ward_id;
  END IF;

  INSERT INTO public.geography_approvals (
    ward_boundary_version_id, ward_id, action, previous_status, new_status,
    reviewer_id, reviewer_role, notes, validation_snapshot
  ) VALUES (
    v_ver.id, v_ver.ward_id, p_action, v_ver.verification_status, v_new_ver_status,
    v_actor, v_role, p_notes, v_ver.validation_report
  );

  INSERT INTO public.audit_logs (
    actor_id, actor_role, action, resource_type, resource_id, outcome, metadata
  ) VALUES (
    v_actor, v_role, 'geography_' || p_action, 'ward_boundary_versions', v_ver.id::text, 'success',
    jsonb_build_object(
      'ward_id', v_ver.ward_id,
      'previous_status', v_ver.verification_status,
      'new_status', v_new_ver_status,
      'is_authoritative', v_make_authoritative,
      'notes', p_notes
    )
  );

  RETURN jsonb_build_object(
    'version_id', v_ver.id,
    'ward_id', v_ver.ward_id,
    'verification_status', v_new_ver_status,
    'is_authoritative', v_make_authoritative
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.get_gis_ward_geojson() TO authenticated;
GRANT EXECUTE ON FUNCTION public.submit_candidate_ward_boundary(
  UUID, JSONB, TEXT, TEXT, TEXT, DATE, TEXT, NUMERIC, TEXT, TEXT, UUID, BOOLEAN
) TO authenticated;
GRANT EXECUTE ON FUNCTION public.review_ward_boundary_version(UUID, TEXT, TEXT) TO authenticated;
