-- Phase 8 Fix Migration 0017: Team Member Management Grants, RLS, and Audited RPC
-- Root cause: 202612010008 and 202612020012 only granted SELECT on public.team_members,
-- leaving no authorized workflow to add/remove workers or supervisors after creating a team.

SET search_path = public, extensions, pg_temp;

GRANT INSERT, UPDATE ON public.team_members TO authenticated;

DROP POLICY IF EXISTS "user_roles_select_own_or_ops" ON public.user_roles;
CREATE POLICY "user_roles_select_own_or_ops"
  ON public.user_roles FOR SELECT TO authenticated
  USING (
    user_id = auth.uid()
    OR private.has_citywide_ops_role()
    OR (
      private.has_any_role(ARRAY['ward_officer']::public.app_role[])
      AND role IN ('sanitation_worker'::public.app_role, 'supervisor'::public.app_role)
      AND (ward_id IS NULL OR private.can_access_ward(ward_id))
    )
  );

DROP POLICY IF EXISTS "team_members_manage_ops" ON public.team_members;
CREATE POLICY "team_members_manage_ops"
  ON public.team_members FOR ALL TO authenticated
  USING (
    private.has_citywide_ops_role()
    OR (
      private.has_any_role(ARRAY['ward_officer']::public.app_role[])
      AND EXISTS (
        SELECT 1
        FROM public.sanitation_teams st
        WHERE st.id = team_members.team_id
          AND private.can_access_ward(st.ward_id)
      )
    )
  )
  WITH CHECK (
    private.has_citywide_ops_role()
    OR (
      private.has_any_role(ARRAY['ward_officer']::public.app_role[])
      AND EXISTS (
        SELECT 1
        FROM public.sanitation_teams st
        WHERE st.id = team_members.team_id
          AND private.can_access_ward(st.ward_id)
      )
    )
  );

CREATE OR REPLACE FUNCTION public.manage_team_member(
  p_team_id UUID,
  p_user_id UUID,
  p_member_role public.app_role DEFAULT 'sanitation_worker',
  p_action TEXT DEFAULT 'add'
)
RETURNS TABLE (
  membership_id UUID,
  assigned_team_id UUID,
  assigned_user_id UUID,
  assigned_role public.app_role,
  membership_active BOOLEAN
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
DECLARE
  v_actor UUID := auth.uid();
  v_actor_role public.app_role;
  v_action TEXT := lower(trim(COALESCE(p_action, 'add')));
  v_team public.sanitation_teams%ROWTYPE;
  v_target_profile public.profiles%ROWTYPE;
  v_membership_id UUID;
  v_existing_role public.app_role;
BEGIN
  IF NOT private.is_active_user() THEN
    RAISE EXCEPTION 'Account is not active' USING ERRCODE = '42501';
  END IF;

  v_actor_role := private.primary_actor_role(v_actor);
  IF v_actor_role NOT IN ('super_admin', 'commissioner', 'sanitation_officer', 'ward_officer') OR v_actor_role IS NULL THEN
    RAISE EXCEPTION 'Forbidden: insufficient privileges to manage team rosters' USING ERRCODE = '42501';
  END IF;

  IF v_action NOT IN ('add', 'remove') THEN
    RAISE EXCEPTION 'Unsupported team member action: %', p_action USING ERRCODE = '22023';
  END IF;

  SELECT st.* INTO v_team
  FROM public.sanitation_teams st
  WHERE st.id = p_team_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Sanitation team not found' USING ERRCODE = 'P0002';
  END IF;

  IF v_actor_role = 'ward_officer' AND NOT private.can_access_ward(v_team.ward_id) THEN
    RAISE EXCEPTION 'Forbidden: cross-ward team roster change denied' USING ERRCODE = '42501';
  END IF;

  SELECT p.* INTO v_target_profile
  FROM public.profiles p
  WHERE p.id = p_user_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Staff user profile not found' USING ERRCODE = 'P0002';
  END IF;

  IF v_action = 'add' THEN
    IF NOT v_team.is_active THEN
      RAISE EXCEPTION 'Cannot add members to an inactive sanitation team' USING ERRCODE = '22023';
    END IF;

    IF p_member_role NOT IN ('supervisor', 'sanitation_worker') THEN
      RAISE EXCEPTION 'Team member role must be supervisor or sanitation_worker' USING ERRCODE = '22023';
    END IF;

    IF v_target_profile.account_status <> 'active' OR v_target_profile.deleted_at IS NOT NULL THEN
      RAISE EXCEPTION 'Selected staff account is not active' USING ERRCODE = '22023';
    END IF;

    PERFORM 1
    FROM public.user_roles ur
    WHERE ur.user_id = p_user_id
      AND ur.is_active = true
      AND ur.revoked_at IS NULL
      AND ur.role IN ('sanitation_worker'::public.app_role, 'supervisor'::public.app_role);
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Selected user does not hold an active sanitation_worker or supervisor role' USING ERRCODE = '22023';
    END IF;

    SELECT tm.id INTO v_membership_id
    FROM public.team_members tm
    WHERE tm.team_id = p_team_id
      AND tm.user_id = p_user_id
      AND tm.is_active = true
    FOR UPDATE;

    IF FOUND THEN
      UPDATE public.team_members tm
      SET member_role = p_member_role,
          assigned_by = v_actor,
          updated_at = now()
      WHERE tm.id = v_membership_id;
    ELSE
      INSERT INTO public.team_members (
        team_id, user_id, member_role, is_active, joined_at, assigned_by
      ) VALUES (
        p_team_id, p_user_id, p_member_role, true, now(), v_actor
      )
      RETURNING id INTO v_membership_id;
    END IF;

    IF p_member_role = 'supervisor' THEN
      UPDATE public.sanitation_teams st
      SET supervisor_id = p_user_id,
          version = st.version + 1
      WHERE st.id = p_team_id
        AND st.supervisor_id IS DISTINCT FROM p_user_id;
    END IF;

    BEGIN
      UPDATE public.user_roles ur
      SET team_id = p_team_id,
          ward_id = COALESCE(ur.ward_id, v_team.ward_id)
      WHERE ur.id = (
        SELECT ur2.id
        FROM public.user_roles ur2
        WHERE ur2.user_id = p_user_id
          AND ur2.is_active = true
          AND ur2.revoked_at IS NULL
          AND ur2.role IN ('sanitation_worker'::public.app_role, 'supervisor'::public.app_role)
        ORDER BY CASE WHEN ur2.role = p_member_role THEN 0 ELSE 1 END, ur2.created_at ASC
        LIMIT 1
      );
    EXCEPTION WHEN unique_violation THEN
      NULL;
    END;

    INSERT INTO public.audit_logs (
      actor_id, actor_role, action, resource_type, resource_id, outcome, after_state, metadata
    ) VALUES (
      v_actor, v_actor_role, 'add_team_member', 'team_members', v_membership_id::text, 'success',
      jsonb_build_object('team_id', p_team_id, 'user_id', p_user_id, 'member_role', p_member_role, 'is_active', true),
      jsonb_build_object('ward_id', v_team.ward_id, 'team_code', v_team.team_code)
    );

    RETURN QUERY SELECT v_membership_id, p_team_id, p_user_id, p_member_role, true;
    RETURN;
  END IF;

  -- Action = 'remove'
  SELECT tm.id, tm.member_role INTO v_membership_id, v_existing_role
  FROM public.team_members tm
  WHERE tm.team_id = p_team_id
    AND tm.user_id = p_user_id
    AND tm.is_active = true
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Active team membership not found' USING ERRCODE = 'P0002';
  END IF;

  UPDATE public.team_members tm
  SET is_active = false,
      left_at = now(),
      updated_at = now()
  WHERE tm.id = v_membership_id;

  UPDATE public.sanitation_teams st
  SET supervisor_id = NULL,
      version = st.version + 1
  WHERE st.id = p_team_id
    AND st.supervisor_id = p_user_id;

  BEGIN
    UPDATE public.user_roles ur
    SET team_id = NULL
    WHERE ur.user_id = p_user_id
      AND ur.team_id = p_team_id
      AND ur.is_active = true;
  EXCEPTION WHEN unique_violation THEN
    NULL;
  END;

  INSERT INTO public.audit_logs (
    actor_id, actor_role, action, resource_type, resource_id, outcome, after_state, metadata
  ) VALUES (
    v_actor, v_actor_role, 'remove_team_member', 'team_members', v_membership_id::text, 'success',
    jsonb_build_object('team_id', p_team_id, 'user_id', p_user_id, 'member_role', v_existing_role, 'is_active', false),
    jsonb_build_object('ward_id', v_team.ward_id, 'team_code', v_team.team_code)
  );

  RETURN QUERY SELECT v_membership_id, p_team_id, p_user_id, v_existing_role, false;
END;
$$;

GRANT EXECUTE ON FUNCTION public.manage_team_member(UUID, UUID, public.app_role, TEXT) TO authenticated;
