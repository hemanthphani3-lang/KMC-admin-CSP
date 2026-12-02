-- Phase 1 Migration 0004: Workforce, Assignments, Checklists, Evidence & Cleanup Verification
-- Tables: assignments, assignment_history, task_checklists, task_evidence, cleanup_verifications

SET search_path = public, extensions, pg_temp;

CREATE TABLE public.assignments (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  report_id UUID NOT NULL REFERENCES public.waste_reports(id) ON DELETE CASCADE,
  team_id UUID REFERENCES public.sanitation_teams(id),
  assigned_worker_id UUID REFERENCES public.profiles(id),
  supervisor_id UUID REFERENCES public.profiles(id),
  assigned_by UUID NOT NULL REFERENCES public.profiles(id),
  status public.assignment_status_type NOT NULL DEFAULT 'active',
  priority public.report_priority NOT NULL DEFAULT 'medium',
  instructions TEXT CHECK (instructions IS NULL OR char_length(instructions) <= 1000),
  due_at TIMESTAMPTZ,
  started_at TIMESTAMPTZ,
  submitted_at TIMESTAMPTZ,
  revoked_at TIMESTAMPTZ,
  revoked_reason TEXT,
  is_current BOOLEAN NOT NULL DEFAULT true,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  version INT NOT NULL DEFAULT 1 CHECK (version >= 1),
  CONSTRAINT chk_assignments_target_present CHECK (team_id IS NOT NULL OR assigned_worker_id IS NOT NULL)
);

CREATE UNIQUE INDEX uq_assignments_current_report
  ON public.assignments (report_id)
  WHERE is_current = true;

CREATE INDEX idx_assignments_worker_active
  ON public.assignments (assigned_worker_id, status)
  WHERE is_current = true;

CREATE INDEX idx_assignments_team_active
  ON public.assignments (team_id, status)
  WHERE is_current = true;

CREATE TRIGGER trg_assignments_updated_at
  BEFORE UPDATE ON public.assignments
  FOR EACH ROW EXECUTE FUNCTION private.set_updated_at();

ALTER TABLE public.waste_reports
  ADD COLUMN IF NOT EXISTS active_assignment_id UUID
  REFERENCES public.assignments(id)
  DEFERRABLE INITIALLY DEFERRED;

CREATE TABLE public.assignment_history (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  assignment_id UUID NOT NULL REFERENCES public.assignments(id) ON DELETE CASCADE,
  report_id UUID NOT NULL REFERENCES public.waste_reports(id) ON DELETE CASCADE,
  action TEXT NOT NULL CHECK (action IN ('created', 'started', 'reassigned', 'revoked', 'completed_submitted', 'rework_requested', 'verified')),
  previous_worker_id UUID REFERENCES public.profiles(id),
  new_worker_id UUID REFERENCES public.profiles(id),
  previous_team_id UUID REFERENCES public.sanitation_teams(id),
  new_team_id UUID REFERENCES public.sanitation_teams(id),
  actor_id UUID NOT NULL REFERENCES public.profiles(id),
  reason TEXT,
  assignment_version INT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_assignment_history_report ON public.assignment_history (report_id, created_at ASC);

CREATE TABLE public.task_checklists (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  assignment_id UUID NOT NULL REFERENCES public.assignments(id) ON DELETE CASCADE,
  report_id UUID NOT NULL REFERENCES public.waste_reports(id) ON DELETE CASCADE,
  step_code TEXT NOT NULL,
  step_label_en TEXT NOT NULL,
  step_label_te TEXT NOT NULL,
  is_required BOOLEAN NOT NULL DEFAULT true,
  is_completed BOOLEAN NOT NULL DEFAULT false,
  completed_by UUID REFERENCES public.profiles(id),
  completed_at TIMESTAMPTZ,
  notes TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (assignment_id, step_code)
);

CREATE INDEX idx_task_checklists_assignment ON public.task_checklists (assignment_id);

CREATE TRIGGER trg_task_checklists_updated_at
  BEFORE UPDATE ON public.task_checklists
  FOR EACH ROW EXECUTE FUNCTION private.set_updated_at();

CREATE TABLE public.task_evidence (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  assignment_id UUID NOT NULL REFERENCES public.assignments(id) ON DELETE CASCADE,
  report_id UUID NOT NULL REFERENCES public.waste_reports(id) ON DELETE CASCADE,
  submitted_by UUID NOT NULL REFERENCES public.profiles(id),
  evidence_phase public.evidence_phase_type NOT NULL,
  storage_bucket TEXT NOT NULL DEFAULT 'task-evidence-private',
  storage_path TEXT NOT NULL UNIQUE,
  mime_type TEXT NOT NULL CHECK (mime_type IN ('image/jpeg', 'image/png', 'image/webp')),
  byte_size BIGINT NOT NULL CHECK (byte_size > 0 AND byte_size <= 5242880),
  sha256_hash TEXT NOT NULL,
  captured_location geometry(Point, 4326),
  captured_accuracy_m NUMERIC(8, 2),
  distance_from_report_m NUMERIC(10, 2),
  is_location_anomalous BOOLEAN NOT NULL DEFAULT false,
  device_captured_at TIMESTAMPTZ NOT NULL,
  server_received_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  client_action_id UUID,
  upload_status public.media_upload_status NOT NULL DEFAULT 'uploaded',
  notes TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_task_evidence_assignment ON public.task_evidence (assignment_id, evidence_phase);
CREATE INDEX idx_task_evidence_loc_gist ON public.task_evidence USING GIST (captured_location);

CREATE TABLE public.cleanup_verifications (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  assignment_id UUID NOT NULL REFERENCES public.assignments(id) ON DELETE CASCADE,
  report_id UUID NOT NULL REFERENCES public.waste_reports(id) ON DELETE CASCADE,
  submitted_by UUID NOT NULL REFERENCES public.profiles(id),
  submission_notes TEXT,
  submitted_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  verifier_id UUID REFERENCES public.profiles(id),
  decision TEXT NOT NULL DEFAULT 'pending' CHECK (decision IN ('pending', 'approved', 'rework_required')),
  decision_reason TEXT,
  checklist_verified BOOLEAN NOT NULL DEFAULT false,
  evidence_verified BOOLEAN NOT NULL DEFAULT false,
  verified_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT chk_cleanup_verifier_distinct CHECK (verifier_id IS NULL OR verifier_id <> submitted_by)
);

CREATE INDEX idx_cleanup_verifications_report ON public.cleanup_verifications (report_id, decision, submitted_at DESC);

CREATE TRIGGER trg_cleanup_verifications_updated_at
  BEFORE UPDATE ON public.cleanup_verifications
  FOR EACH ROW EXECUTE FUNCTION private.set_updated_at();
