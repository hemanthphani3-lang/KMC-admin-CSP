-- Phase 1 Migration 0003: Waste Categories, Service Targets, Complaints, Media & History
-- Tables: waste_categories, service_targets, waste_reports, report_media,
--         report_location_history, report_status_history, report_events, report_duplicates

SET search_path = public, extensions, pg_temp;

CREATE TABLE public.waste_categories (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  code TEXT NOT NULL UNIQUE,
  name_en TEXT NOT NULL,
  name_te TEXT NOT NULL,
  description_en TEXT,
  default_priority public.report_priority NOT NULL DEFAULT 'medium',
  requires_photo BOOLEAN NOT NULL DEFAULT true,
  is_active BOOLEAN NOT NULL DEFAULT true,
  sort_order INT NOT NULL DEFAULT 0,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TRIGGER trg_waste_categories_updated_at
  BEFORE UPDATE ON public.waste_categories
  FOR EACH ROW EXECUTE FUNCTION private.set_updated_at();

CREATE TABLE public.service_targets (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  category_id UUID REFERENCES public.waste_categories(id),
  priority public.report_priority NOT NULL,
  triage_sla_minutes INT NOT NULL CHECK (triage_sla_minutes > 0),
  assignment_sla_minutes INT NOT NULL CHECK (assignment_sla_minutes > 0),
  resolution_sla_minutes INT NOT NULL CHECK (resolution_sla_minutes > 0),
  verification_sla_minutes INT NOT NULL CHECK (verification_sla_minutes > 0),
  reopen_window_days INT NOT NULL DEFAULT 7 CHECK (reopen_window_days >= 1),
  escalation_after_minutes INT NOT NULL CHECK (escalation_after_minutes > 0),
  is_active BOOLEAN NOT NULL DEFAULT true,
  effective_from TIMESTAMPTZ NOT NULL DEFAULT now(),
  effective_to TIMESTAMPTZ,
  created_by UUID REFERENCES public.profiles(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_service_targets_lookup
  ON public.service_targets (category_id, priority, is_active);

CREATE TRIGGER trg_service_targets_updated_at
  BEFORE UPDATE ON public.service_targets
  FOR EACH ROW EXECUTE FUNCTION private.set_updated_at();

CREATE SEQUENCE IF NOT EXISTS public.waste_report_tracking_seq START WITH 100001;

CREATE TABLE public.waste_reports (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tracking_number TEXT NOT NULL UNIQUE,
  idempotency_key UUID NOT NULL,
  reporter_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  category_id UUID NOT NULL REFERENCES public.waste_categories(id) ON DELETE RESTRICT,
  status public.report_status NOT NULL DEFAULT 'submitted',
  priority public.report_priority NOT NULL DEFAULT 'medium',
  description TEXT CHECK (description IS NULL OR char_length(description) <= 2000),
  landmark_text TEXT CHECK (landmark_text IS NULL OR char_length(landmark_text) <= 250),
  original_location geometry(Point, 4326) NOT NULL,
  current_location geometry(Point, 4326) NOT NULL,
  location_accuracy_m NUMERIC(8, 2) CHECK (location_accuracy_m IS NULL OR location_accuracy_m >= 0),
  location_source public.location_source_type NOT NULL,
  ward_id UUID REFERENCES public.wards(id),
  locality_id UUID REFERENCES public.localities(id),
  geography_confirmed BOOLEAN NOT NULL DEFAULT false,
  out_of_jurisdiction BOOLEAN NOT NULL DEFAULT false,
  canonical_report_id UUID REFERENCES public.waste_reports(id),
  reopen_count INT NOT NULL DEFAULT 0 CHECK (reopen_count >= 0),
  rework_count INT NOT NULL DEFAULT 0 CHECK (rework_count >= 0),
  sla_due_at TIMESTAMPTZ,
  submitted_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  verified_at TIMESTAMPTZ,
  assigned_at TIMESTAMPTZ,
  resolved_at TIMESTAMPTZ,
  closed_by UUID REFERENCES public.profiles(id),
  soft_deleted_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  version INT NOT NULL DEFAULT 1 CHECK (version >= 1),
  CONSTRAINT uq_waste_reports_reporter_idempotency UNIQUE (reporter_id, idempotency_key),
  CONSTRAINT chk_waste_reports_not_self_canonical CHECK (canonical_report_id IS NULL OR canonical_report_id <> id)
);

CREATE INDEX idx_waste_reports_current_loc_gist ON public.waste_reports USING GIST (current_location);
CREATE INDEX idx_waste_reports_original_loc_gist ON public.waste_reports USING GIST (original_location);
CREATE INDEX idx_waste_reports_ward_status ON public.waste_reports (ward_id, status, submitted_at DESC) WHERE soft_deleted_at IS NULL;
CREATE INDEX idx_waste_reports_reporter ON public.waste_reports (reporter_id, submitted_at DESC) WHERE soft_deleted_at IS NULL;
CREATE INDEX idx_waste_reports_sla ON public.waste_reports (sla_due_at, status) WHERE soft_deleted_at IS NULL;

CREATE TRIGGER trg_waste_reports_updated_at
  BEFORE UPDATE ON public.waste_reports
  FOR EACH ROW EXECUTE FUNCTION private.set_updated_at();

CREATE TABLE public.report_media (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  report_id UUID NOT NULL REFERENCES public.waste_reports(id) ON DELETE CASCADE,
  uploaded_by UUID NOT NULL REFERENCES public.profiles(id),
  storage_bucket TEXT NOT NULL DEFAULT 'report-media-private',
  storage_path TEXT NOT NULL UNIQUE,
  mime_type TEXT NOT NULL CHECK (mime_type IN ('image/jpeg', 'image/png', 'image/webp')),
  byte_size BIGINT NOT NULL CHECK (byte_size > 0 AND byte_size <= 5242880),
  sha256_hash TEXT NOT NULL,
  perceptual_hash TEXT,
  width_px INT CHECK (width_px IS NULL OR width_px > 0),
  height_px INT CHECK (height_px IS NULL OR height_px > 0),
  exif_stripped BOOLEAN NOT NULL DEFAULT false,
  media_role TEXT NOT NULL DEFAULT 'initial_report' CHECK (media_role IN ('initial_report', 'reopen_evidence', 'supplemental')),
  is_suspicious_reuse BOOLEAN NOT NULL DEFAULT false,
  upload_status public.media_upload_status NOT NULL DEFAULT 'uploaded',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_report_media_report ON public.report_media (report_id);
CREATE INDEX idx_report_media_sha256 ON public.report_media (sha256_hash);

CREATE TABLE public.report_location_history (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  report_id UUID NOT NULL REFERENCES public.waste_reports(id) ON DELETE CASCADE,
  changed_by UUID NOT NULL REFERENCES public.profiles(id),
  location geometry(Point, 4326) NOT NULL,
  location_accuracy_m NUMERIC(8, 2),
  location_source public.location_source_type NOT NULL,
  ward_id UUID REFERENCES public.wards(id),
  geography_confirmed BOOLEAN NOT NULL DEFAULT false,
  change_reason TEXT,
  recorded_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_report_location_history_report ON public.report_location_history (report_id, recorded_at ASC);

CREATE TABLE public.report_status_history (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  report_id UUID NOT NULL REFERENCES public.waste_reports(id) ON DELETE CASCADE,
  from_status public.report_status,
  to_status public.report_status NOT NULL,
  changed_by UUID NOT NULL REFERENCES public.profiles(id),
  actor_role public.app_role NOT NULL,
  reason_code TEXT,
  reason_text TEXT,
  metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
  report_version INT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_report_status_history_report ON public.report_status_history (report_id, created_at ASC);

CREATE TABLE public.report_events (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  report_id UUID NOT NULL REFERENCES public.waste_reports(id) ON DELETE CASCADE,
  event_type TEXT NOT NULL,
  actor_id UUID REFERENCES public.profiles(id),
  actor_role public.app_role,
  summary TEXT NOT NULL,
  reference_table TEXT,
  reference_id UUID,
  is_citizen_visible BOOLEAN NOT NULL DEFAULT false,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_report_events_report ON public.report_events (report_id, created_at ASC);

CREATE TABLE public.report_duplicates (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  duplicate_report_id UUID NOT NULL UNIQUE REFERENCES public.waste_reports(id) ON DELETE CASCADE,
  canonical_report_id UUID NOT NULL REFERENCES public.waste_reports(id) ON DELETE CASCADE,
  match_source TEXT NOT NULL CHECK (match_source IN ('spatial_proximity', 'image_similarity', 'officer_review')),
  distance_meters NUMERIC(10, 2),
  similarity_score NUMERIC(5, 4),
  status TEXT NOT NULL DEFAULT 'candidate' CHECK (status IN ('candidate', 'confirmed', 'dismissed')),
  reviewed_by UUID REFERENCES public.profiles(id),
  review_notes TEXT,
  reviewed_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT chk_report_duplicates_distinct CHECK (duplicate_report_id <> canonical_report_id)
);

CREATE INDEX idx_report_duplicates_canonical ON public.report_duplicates (canonical_report_id, status);

CREATE TRIGGER trg_report_duplicates_updated_at
  BEFORE UPDATE ON public.report_duplicates
  FOR EACH ROW EXECUTE FUNCTION private.set_updated_at();
