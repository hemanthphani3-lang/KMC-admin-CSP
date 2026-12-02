-- Phase 1 Migration 0006: Security Helper Functions, Append-Only Guards, and Auth Sync Trigger

SET search_path = public, extensions, pg_temp;

CREATE OR REPLACE FUNCTION private.is_active_user()
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
  SELECT auth.uid() IS NOT NULL
    AND EXISTS (
      SELECT 1
      FROM public.profiles p
      WHERE p.id = auth.uid()
        AND p.account_status = 'active'
        AND p.deleted_at IS NULL
    );
$$;

CREATE OR REPLACE FUNCTION private.has_any_role(p_roles public.app_role[])
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
  SELECT private.is_active_user()
    AND EXISTS (
      SELECT 1
      FROM public.user_roles ur
      WHERE ur.user_id = auth.uid()
        AND ur.is_active = true
        AND ur.revoked_at IS NULL
        AND ur.role = ANY(p_roles)
    );
$$;

CREATE OR REPLACE FUNCTION private.has_citywide_ops_role()
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
  SELECT private.has_any_role(
    ARRAY['super_admin', 'commissioner', 'sanitation_officer']::public.app_role[]
  );
$$;

CREATE OR REPLACE FUNCTION private.can_access_ward(p_ward_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
  SELECT private.is_active_user() AND (
    private.has_citywide_ops_role()
    OR (
      p_ward_id IS NOT NULL
      AND EXISTS (
        SELECT 1
        FROM public.user_roles ur
        WHERE ur.user_id = auth.uid()
          AND ur.is_active = true
          AND ur.revoked_at IS NULL
          AND ur.role IN ('ward_officer', 'supervisor')
          AND ur.ward_id = p_ward_id
      )
    )
  );
$$;

CREATE OR REPLACE FUNCTION private.is_assigned_worker_for_report(p_report_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
  SELECT private.is_active_user()
    AND EXISTS (
      SELECT 1
      FROM public.assignments a
      WHERE a.report_id = p_report_id
        AND a.is_current = true
        AND a.status <> 'revoked'
        AND (
          a.assigned_worker_id = auth.uid()
          OR a.supervisor_id = auth.uid()
          OR EXISTS (
            SELECT 1
            FROM public.team_members tm
            WHERE tm.team_id = a.team_id
              AND tm.user_id = auth.uid()
              AND tm.is_active = true
              AND tm.member_role = 'supervisor'
          )
        )
    );
$$;

CREATE OR REPLACE FUNCTION private.is_report_owner(p_report_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
  SELECT private.is_active_user()
    AND EXISTS (
      SELECT 1
      FROM public.waste_reports wr
      WHERE wr.id = p_report_id
        AND wr.reporter_id = auth.uid()
        AND wr.soft_deleted_at IS NULL
    );
$$;

CREATE OR REPLACE FUNCTION private.primary_actor_role(p_user_id UUID)
RETURNS public.app_role
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
  SELECT ur.role
  FROM public.user_roles ur
  WHERE ur.user_id = p_user_id
    AND ur.is_active = true
    AND ur.revoked_at IS NULL
  ORDER BY CASE ur.role
    WHEN 'super_admin' THEN 1
    WHEN 'commissioner' THEN 2
    WHEN 'sanitation_officer' THEN 3
    WHEN 'ward_officer' THEN 4
    WHEN 'supervisor' THEN 5
    WHEN 'sanitation_worker' THEN 6
    WHEN 'citizen' THEN 7
  END
  LIMIT 1;
$$;

CREATE OR REPLACE FUNCTION private.prevent_append_only_mutation()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  RAISE EXCEPTION 'Table % is append-only; UPDATE and DELETE are prohibited', TG_TABLE_NAME
    USING ERRCODE = '42501';
END;
$$;

CREATE TRIGGER trg_audit_logs_immutable
  BEFORE UPDATE OR DELETE ON public.audit_logs
  FOR EACH ROW EXECUTE FUNCTION private.prevent_append_only_mutation();

CREATE TRIGGER trg_data_access_logs_immutable
  BEFORE UPDATE OR DELETE ON public.data_access_logs
  FOR EACH ROW EXECUTE FUNCTION private.prevent_append_only_mutation();

CREATE TRIGGER trg_report_status_history_immutable
  BEFORE UPDATE OR DELETE ON public.report_status_history
  FOR EACH ROW EXECUTE FUNCTION private.prevent_append_only_mutation();

CREATE TRIGGER trg_report_location_history_immutable
  BEFORE UPDATE OR DELETE ON public.report_location_history
  FOR EACH ROW EXECUTE FUNCTION private.prevent_append_only_mutation();

CREATE TRIGGER trg_assignment_history_immutable
  BEFORE UPDATE OR DELETE ON public.assignment_history
  FOR EACH ROW EXECUTE FUNCTION private.prevent_append_only_mutation();

CREATE TRIGGER trg_report_events_immutable
  BEFORE UPDATE OR DELETE ON public.report_events
  FOR EACH ROW EXECUTE FUNCTION private.prevent_append_only_mutation();

-- Sync auth.users -> profiles safely without ever trusting client-supplied role metadata.
CREATE OR REPLACE FUNCTION private.handle_auth_user_sync()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, extensions, pg_temp
AS $$
DECLARE
  v_full_name TEXT;
  v_status public.account_status;
  v_is_staff_invite BOOLEAN;
BEGIN
  v_full_name := COALESCE(
    NULLIF(trim(NEW.raw_user_meta_data ->> 'full_name'), ''),
    split_part(COALESCE(NEW.email, 'citizen@kmc.local'), '@', 1)
  );
  IF char_length(v_full_name) < 2 THEN
    v_full_name := 'KMC User';
  END IF;

  v_status := CASE
    WHEN NEW.email_confirmed_at IS NOT NULL THEN 'active'::public.account_status
    ELSE 'pending_verification'::public.account_status
  END;

  IF TG_OP = 'INSERT' THEN
    INSERT INTO public.profiles (id, full_name, email, account_status)
    VALUES (NEW.id, left(v_full_name, 150), lower(COALESCE(NEW.email, NEW.id::text || '@unknown.local')), v_status)
    ON CONFLICT (id) DO NOTHING;

    SELECT EXISTS (
      SELECT 1 FROM public.staff_invitations si
      WHERE lower(si.email) = lower(COALESCE(NEW.email, ''))
        AND si.status IN ('pending', 'accepted')
    ) INTO v_is_staff_invite;

    IF NOT v_is_staff_invite
       AND COALESCE(NEW.raw_app_meta_data ->> 'provisioning_mode', '') <> 'staff_invite'
    THEN
      INSERT INTO public.user_roles (user_id, role, is_active)
      VALUES (NEW.id, 'citizen', true)
      ON CONFLICT DO NOTHING;
    END IF;
  ELSIF TG_OP = 'UPDATE' THEN
    IF OLD.email_confirmed_at IS NULL AND NEW.email_confirmed_at IS NOT NULL THEN
      UPDATE public.profiles
      SET account_status = 'active',
          version = version + 1
      WHERE id = NEW.id
        AND account_status = 'pending_verification';
    END IF;

    IF NEW.email IS DISTINCT FROM OLD.email AND NEW.email IS NOT NULL THEN
      UPDATE public.profiles
      SET email = lower(NEW.email),
          version = version + 1
      WHERE id = NEW.id;
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_created_or_verified ON auth.users;
CREATE TRIGGER on_auth_user_created_or_verified
  AFTER INSERT OR UPDATE OF email_confirmed_at, email ON auth.users
  FOR EACH ROW EXECUTE FUNCTION private.handle_auth_user_sync();
