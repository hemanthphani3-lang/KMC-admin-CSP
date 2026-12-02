-- Phase 2 Migration 0010: GIS Control Room Spatial Projection RPCs (Scoped via Ward RLS)

SET search_path = public, extensions, pg_temp;

CREATE OR REPLACE FUNCTION public.get_gis_ward_geojson()
RETURNS TABLE (
  ward_id UUID,
  ward_code TEXT,
  ward_name_en TEXT,
  boundary_status public.boundary_status_type,
  is_authoritative BOOLEAN,
  geography_source TEXT,
  boundary_geojson JSONB,
  centroid_lat DOUBLE PRECISION,
  centroid_lng DOUBLE PRECISION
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
    w.geography_source,
    CASE WHEN w.boundary_geom IS NOT NULL THEN ST_AsGeoJSON(w.boundary_geom)::jsonb ELSE NULL END AS boundary_geojson,
    CASE WHEN w.centroid_geom IS NOT NULL THEN ST_Y(w.centroid_geom) ELSE NULL END AS centroid_lat,
    CASE WHEN w.centroid_geom IS NOT NULL THEN ST_X(w.centroid_geom) ELSE NULL END AS centroid_lng
  FROM public.wards w
  WHERE w.is_active = true
    AND private.can_access_ward(w.id)
  ORDER BY w.ward_code ASC;
$$;

CREATE OR REPLACE FUNCTION public.get_gis_complaint_points(
  p_status public.report_status DEFAULT NULL,
  p_category_id UUID DEFAULT NULL,
  p_priority public.report_priority DEFAULT NULL,
  p_from TIMESTAMPTZ DEFAULT (now() - interval '30 days'),
  p_to TIMESTAMPTZ DEFAULT now(),
  p_ward_id UUID DEFAULT NULL
)
RETURNS TABLE (
  report_id UUID,
  tracking_number TEXT,
  status public.report_status,
  priority public.report_priority,
  category_id UUID,
  category_code TEXT,
  category_name_en TEXT,
  ward_id UUID,
  ward_code TEXT,
  geography_confirmed BOOLEAN,
  out_of_jurisdiction BOOLEAN,
  lat DOUBLE PRECISION,
  lng DOUBLE PRECISION,
  location_accuracy_m NUMERIC,
  location_source public.location_source_type,
  submitted_at TIMESTAMPTZ,
  sla_due_at TIMESTAMPTZ,
  version INT
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
  SELECT
    wr.id AS report_id,
    wr.tracking_number,
    wr.status,
    wr.priority,
    wr.category_id,
    wc.code AS category_code,
    wc.name_en AS category_name_en,
    wr.ward_id,
    w.ward_code,
    wr.geography_confirmed,
    wr.out_of_jurisdiction,
    ST_Y(wr.current_location) AS lat,
    ST_X(wr.current_location) AS lng,
    wr.location_accuracy_m,
    wr.location_source,
    wr.submitted_at,
    wr.sla_due_at,
    wr.version
  FROM public.waste_reports wr
  JOIN public.waste_categories wc ON wc.id = wr.category_id
  LEFT JOIN public.wards w ON w.id = wr.ward_id
  WHERE wr.soft_deleted_at IS NULL
    AND wr.submitted_at BETWEEN p_from AND p_to
    AND (p_status IS NULL OR wr.status = p_status)
    AND (p_category_id IS NULL OR wr.category_id = p_category_id)
    AND (p_priority IS NULL OR wr.priority = p_priority)
    AND (p_ward_id IS NULL OR wr.ward_id = p_ward_id)
    AND (private.has_citywide_ops_role() OR private.can_access_ward(wr.ward_id))
  ORDER BY wr.submitted_at DESC
  LIMIT 1500;
$$;
