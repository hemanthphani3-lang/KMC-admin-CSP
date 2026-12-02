-- Phase 4/8 Fix Migration 0013: Break Mutual RLS Recursion on team_members <-> sanitation_teams
-- and provide SECURITY DEFINER RPC `get_staff_assigned_tasks()` with spatial coordinates & ward metadata.

SET search_path = public, extensions, pg_temp;

-- 1. Non-recursive SECURITY DEFINER helpers for team membership & ward access
CREATE OR REPLACE FUNCTION private.is_member_of_team(p_team_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
  SELECT auth.uid() IS NOT NULL
    AND p_team_id IS NOT NULL
    AND EXISTS (
      SELECT 1
      FROM public.team_members tm
      WHERE tm.team_id = p_team_id
        AND tm.user_id = auth.uid()
        AND tm.is_active = true
    );
$$;

CREATE OR REPLACE FUNCTION private.is_supervisor_of_team(p_team_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
  SELECT auth.uid() IS NOT NULL
    AND p_team_id IS NOT NULL
    AND EXISTS (
      SELECT 1
      FROM public.team_members tm
      WHERE tm.team_id = p_team_id
        AND tm.user_id = auth.uid()
        AND tm.is_active = true
        AND tm.member_role = 'supervisor'
    );
$$;

CREATE OR REPLACE FUNCTION private.can_access_team_ward(p_team_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
  SELECT p_team_id IS NOT NULL
    AND EXISTS (
      SELECT 1
      FROM public.sanitation_teams st
      WHERE st.id = p_team_id
        AND (
          st.supervisor_id = auth.uid()
          OR private.can_access_ward(st.ward_id)
        )
    );
$$;

-- 2. Replace mutually recursive RLS policies
DROP POLICY IF EXISTS "sanitation_teams_select_staff_ops" ON public.sanitation_teams;
CREATE POLICY "sanitation_teams_select_staff_ops"
  ON public.sanitation_teams FOR SELECT TO authenticated
  USING (
    private.has_citywide_ops_role()
    OR private.can_access_ward(ward_id)
    OR supervisor_id = auth.uid()
    OR private.is_member_of_team(id)
  );

DROP POLICY IF EXISTS "team_members_select_staff_ops" ON public.team_members;
CREATE POLICY "team_members_select_staff_ops"
  ON public.team_members FOR SELECT TO authenticated
  USING (
    user_id = auth.uid()
    OR private.has_citywide_ops_role()
    OR private.can_access_team_ward(team_id)
  );

DROP POLICY IF EXISTS "assignments_select_scoped" ON public.assignments;
CREATE POLICY "assignments_select_scoped"
  ON public.assignments FOR SELECT TO authenticated
  USING (
    private.is_active_user() AND (
      assigned_worker_id = auth.uid()
      OR supervisor_id = auth.uid()
      OR private.has_citywide_ops_role()
      OR private.is_member_of_team(team_id)
      OR EXISTS (
        SELECT 1 FROM public.waste_reports wr
        WHERE wr.id = report_id
          AND private.can_access_ward(wr.ward_id)
      )
    )
  );

-- 3. Dedicated Staff Assigned Tasks RPC returning decoded lat/lng, ward metadata & checklists
CREATE OR REPLACE FUNCTION public.get_staff_assigned_tasks()
RETURNS TABLE (
  assignment_id UUID,
  report_id UUID,
  team_id UUID,
  assigned_worker_id UUID,
  supervisor_id UUID,
  assignment_status public.assignment_status_type,
  report_status public.report_status,
  priority public.report_priority,
  instructions TEXT,
  due_at TIMESTAMPTZ,
  assignment_version INT,
  tracking_number TEXT,
  description TEXT,
  landmark_text TEXT,
  rework_count INT,
  report_version INT,
  target_lat DOUBLE PRECISION,
  target_lng DOUBLE PRECISION,
  location_accuracy_m NUMERIC,
  ward_code TEXT,
  ward_name_en TEXT,
  category_name_en TEXT,
  checklists JSONB
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
BEGIN
  IF NOT private.is_active_user() THEN
    RAISE EXCEPTION 'Forbidden: inactive or unverified account' USING ERRCODE = '42501';
  END IF;

  IF NOT private.has_any_role(
    ARRAY[
      'sanitation_worker',
      'supervisor',
      'ward_officer',
      'sanitation_officer',
      'commissioner',
      'super_admin'
    ]::public.app_role[]
  ) THEN
    RAISE EXCEPTION 'Forbidden: staff role required' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT
    a.id AS assignment_id,
    a.report_id,
    a.team_id,
    a.assigned_worker_id,
    a.supervisor_id,
    a.status AS assignment_status,
    wr.status AS report_status,
    a.priority,
    a.instructions,
    a.due_at,
    a.version AS assignment_version,
    wr.tracking_number,
    wr.description,
    wr.landmark_text,
    wr.rework_count,
    wr.version AS report_version,
    CASE WHEN wr.current_location IS NOT NULL THEN ST_Y(wr.current_location) ELSE NULL END AS target_lat,
    CASE WHEN wr.current_location IS NOT NULL THEN ST_X(wr.current_location) ELSE NULL END AS target_lng,
    wr.location_accuracy_m,
    w.ward_code,
    w.ward_name_en,
    wc.name_en AS category_name_en,
    COALESCE(
      (
        SELECT jsonb_agg(
          jsonb_build_object(
            'id', tc.id,
            'step_code', tc.step_code,
            'step_label_en', tc.step_label_en,
            'step_label_te', tc.step_label_te,
            'is_required', tc.is_required,
            'is_completed', tc.is_completed,
            'notes', tc.notes
          )
          ORDER BY tc.created_at ASC
        )
        FROM public.task_checklists tc
        WHERE tc.assignment_id = a.id
      ),
      '[]'::jsonb
    ) AS checklists
  FROM public.assignments a
  JOIN public.waste_reports wr ON wr.id = a.report_id
  LEFT JOIN public.wards w ON w.id = wr.ward_id
  LEFT JOIN public.waste_categories wc ON wc.id = wr.category_id
  WHERE a.is_current = true
    AND wr.soft_deleted_at IS NULL
    AND (
      a.assigned_worker_id = auth.uid()
      OR a.supervisor_id = auth.uid()
      OR private.is_member_of_team(a.team_id)
      OR private.has_citywide_ops_role()
      OR private.can_access_ward(wr.ward_id)
    )
  ORDER BY a.created_at DESC;
END;
$$;

GRANT EXECUTE ON FUNCTION public.get_staff_assigned_tasks() TO authenticated, service_role;
