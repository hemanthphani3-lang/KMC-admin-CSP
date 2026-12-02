-- Phase 1 Migration 0002: Identity and Geography Domains
-- Tables: profiles, wards, ward_boundary_versions, localities, sanitation_teams,
--         user_roles, team_members, staff_invitations

SET search_path = public, extensions, pg_temp;

CREATE TABLE public.profiles (
  id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  full_name TEXT NOT NULL CHECK (char_length(trim(full_name)) BETWEEN 2 AND 150),
  email TEXT NOT NULL UNIQUE,
  phone TEXT CHECK (phone IS NULL OR char_length(trim(phone)) BETWEEN 8 AND 20),
  employee_id TEXT UNIQUE,
  account_status public.account_status NOT NULL DEFAULT 'pending_verification',
  preferred_locale TEXT NOT NULL DEFAULT 'en' CHECK (preferred_locale IN ('en', 'te')),
  suspension_reason TEXT,
  suspended_at TIMESTAMPTZ,
  suspended_by UUID REFERENCES public.profiles(id),
  deleted_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  version INT NOT NULL DEFAULT 1 CHECK (version >= 1)
);

CREATE TRIGGER trg_profiles_updated_at
  BEFORE UPDATE ON public.profiles
  FOR EACH ROW EXECUTE FUNCTION private.set_updated_at();

CREATE TABLE public.wards (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  ward_code TEXT NOT NULL UNIQUE CHECK (char_length(trim(ward_code)) BETWEEN 1 AND 32),
  ward_name_en TEXT NOT NULL CHECK (char_length(trim(ward_name_en)) BETWEEN 2 AND 120),
  ward_name_te TEXT,
  zone_name TEXT,
  boundary_geom geometry(MultiPolygon, 4326),
  centroid_geom geometry(Point, 4326),
  geography_source TEXT NOT NULL DEFAULT 'unverified_placeholder',
  boundary_status public.boundary_status_type NOT NULL DEFAULT 'unconfirmed',
  is_authoritative BOOLEAN NOT NULL DEFAULT false,
  is_active BOOLEAN NOT NULL DEFAULT true,
  active_boundary_version_id UUID,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  version INT NOT NULL DEFAULT 1 CHECK (version >= 1),
  CONSTRAINT chk_wards_authoritative_consistency CHECK (
    (is_authoritative = false) OR (boundary_status = 'verified_official' AND boundary_geom IS NOT NULL)
  )
);

CREATE INDEX idx_wards_boundary_gist ON public.wards USING GIST (boundary_geom);
CREATE INDEX idx_wards_centroid_gist ON public.wards USING GIST (centroid_geom);
CREATE INDEX idx_wards_active ON public.wards (is_active, boundary_status);

CREATE TRIGGER trg_wards_updated_at
  BEFORE UPDATE ON public.wards
  FOR EACH ROW EXECUTE FUNCTION private.set_updated_at();

CREATE TABLE public.ward_boundary_versions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  ward_id UUID NOT NULL REFERENCES public.wards(id) ON DELETE CASCADE,
  version_number INT NOT NULL CHECK (version_number >= 1),
  boundary_geom geometry(MultiPolygon, 4326) NOT NULL,
  geography_source TEXT NOT NULL,
  source_reference TEXT,
  boundary_status public.boundary_status_type NOT NULL DEFAULT 'unconfirmed',
  is_authoritative BOOLEAN NOT NULL DEFAULT false,
  imported_by UUID REFERENCES public.profiles(id),
  verified_by UUID REFERENCES public.profiles(id),
  verified_at TIMESTAMPTZ,
  effective_from TIMESTAMPTZ,
  effective_to TIMESTAMPTZ,
  notes TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (ward_id, version_number)
);

CREATE INDEX idx_ward_boundary_versions_geom_gist
  ON public.ward_boundary_versions USING GIST (boundary_geom);

ALTER TABLE public.wards
  ADD CONSTRAINT fk_wards_active_boundary_version
  FOREIGN KEY (active_boundary_version_id)
  REFERENCES public.ward_boundary_versions(id)
  DEFERRABLE INITIALLY DEFERRED;

CREATE TABLE public.localities (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  ward_id UUID NOT NULL REFERENCES public.wards(id) ON DELETE RESTRICT,
  locality_code TEXT,
  locality_name_en TEXT NOT NULL CHECK (char_length(trim(locality_name_en)) BETWEEN 2 AND 150),
  locality_name_te TEXT,
  centroid_geom geometry(Point, 4326),
  geography_source TEXT NOT NULL DEFAULT 'unverified_placeholder',
  is_authoritative BOOLEAN NOT NULL DEFAULT false,
  is_active BOOLEAN NOT NULL DEFAULT true,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (ward_id, locality_name_en)
);

CREATE INDEX idx_localities_ward ON public.localities (ward_id, is_active);
CREATE INDEX idx_localities_centroid_gist ON public.localities USING GIST (centroid_geom);

CREATE TRIGGER trg_localities_updated_at
  BEFORE UPDATE ON public.localities
  FOR EACH ROW EXECUTE FUNCTION private.set_updated_at();

CREATE TABLE public.sanitation_teams (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  team_code TEXT NOT NULL UNIQUE,
  team_name TEXT NOT NULL CHECK (char_length(trim(team_name)) BETWEEN 2 AND 120),
  ward_id UUID NOT NULL REFERENCES public.wards(id) ON DELETE RESTRICT,
  supervisor_id UUID REFERENCES public.profiles(id),
  is_active BOOLEAN NOT NULL DEFAULT true,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  version INT NOT NULL DEFAULT 1 CHECK (version >= 1)
);

CREATE INDEX idx_sanitation_teams_ward ON public.sanitation_teams (ward_id, is_active);

CREATE TRIGGER trg_sanitation_teams_updated_at
  BEFORE UPDATE ON public.sanitation_teams
  FOR EACH ROW EXECUTE FUNCTION private.set_updated_at();

CREATE TABLE public.user_roles (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  role public.app_role NOT NULL,
  ward_id UUID REFERENCES public.wards(id),
  team_id UUID REFERENCES public.sanitation_teams(id),
  is_active BOOLEAN NOT NULL DEFAULT true,
  granted_by UUID REFERENCES public.profiles(id),
  granted_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  revoked_by UUID REFERENCES public.profiles(id),
  revoked_at TIMESTAMPTZ,
  revoke_reason TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT chk_user_roles_citizen_unscoped CHECK (
    role <> 'citizen' OR (ward_id IS NULL AND team_id IS NULL)
  ),
  CONSTRAINT chk_user_roles_revoked_consistency CHECK (
    (is_active = true AND revoked_at IS NULL) OR (is_active = false)
  )
);

CREATE UNIQUE INDEX uq_user_roles_active_scope
  ON public.user_roles (
    user_id,
    role,
    COALESCE(ward_id, '00000000-0000-0000-0000-000000000000'::uuid),
    COALESCE(team_id, '00000000-0000-0000-0000-000000000000'::uuid)
  )
  WHERE is_active = true;

CREATE INDEX idx_user_roles_user_active ON public.user_roles (user_id, is_active, role);
CREATE INDEX idx_user_roles_ward ON public.user_roles (ward_id, role) WHERE is_active = true;

CREATE TRIGGER trg_user_roles_updated_at
  BEFORE UPDATE ON public.user_roles
  FOR EACH ROW EXECUTE FUNCTION private.set_updated_at();

CREATE TABLE public.team_members (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  team_id UUID NOT NULL REFERENCES public.sanitation_teams(id) ON DELETE CASCADE,
  user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  member_role public.app_role NOT NULL CHECK (member_role IN ('supervisor', 'sanitation_worker')),
  is_active BOOLEAN NOT NULL DEFAULT true,
  joined_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  left_at TIMESTAMPTZ,
  assigned_by UUID REFERENCES public.profiles(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX uq_team_members_active ON public.team_members (team_id, user_id) WHERE is_active = true;
CREATE INDEX idx_team_members_user ON public.team_members (user_id, is_active);

CREATE TRIGGER trg_team_members_updated_at
  BEFORE UPDATE ON public.team_members
  FOR EACH ROW EXECUTE FUNCTION private.set_updated_at();

CREATE TABLE public.staff_invitations (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  full_name TEXT NOT NULL CHECK (char_length(trim(full_name)) BETWEEN 2 AND 150),
  email TEXT NOT NULL,
  phone TEXT NOT NULL CHECK (char_length(trim(phone)) BETWEEN 8 AND 20),
  employee_id TEXT NOT NULL,
  role public.app_role NOT NULL CHECK (role <> 'citizen'),
  assigned_ward_id UUID REFERENCES public.wards(id),
  assigned_team_id UUID REFERENCES public.sanitation_teams(id),
  status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'accepted', 'expired', 'cancelled', 'revoked')),
  token_hash TEXT NOT NULL UNIQUE,
  invited_by UUID NOT NULL REFERENCES public.profiles(id),
  accepted_by_user_id UUID REFERENCES public.profiles(id),
  expires_at TIMESTAMPTZ NOT NULL,
  accepted_at TIMESTAMPTZ,
  cancelled_at TIMESTAMPTZ,
  cancelled_by UUID REFERENCES public.profiles(id),
  resend_count INT NOT NULL DEFAULT 0 CHECK (resend_count >= 0),
  last_sent_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_staff_invitations_email_status ON public.staff_invitations (lower(email), status);
CREATE INDEX idx_staff_invitations_expires ON public.staff_invitations (expires_at) WHERE status = 'pending';

CREATE TRIGGER trg_staff_invitations_updated_at
  BEFORE UPDATE ON public.staff_invitations
  FOR EACH ROW EXECUTE FUNCTION private.set_updated_at();
