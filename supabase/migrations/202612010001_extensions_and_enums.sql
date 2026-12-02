-- Phase 1 Migration 0001: Extensions, Private Schema, and Canonical Enums
-- Reversible note: Dropping types/schemas requires dropping dependent tables first.

CREATE SCHEMA IF NOT EXISTS extensions;
CREATE SCHEMA IF NOT EXISTS private;

REVOKE ALL ON SCHEMA private FROM PUBLIC;
GRANT USAGE ON SCHEMA private TO authenticated, service_role;

CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE EXTENSION IF NOT EXISTS postgis;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'app_role') THEN
    CREATE TYPE public.app_role AS ENUM (
      'super_admin',
      'commissioner',
      'sanitation_officer',
      'ward_officer',
      'supervisor',
      'sanitation_worker',
      'citizen'
    );
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'account_status') THEN
    CREATE TYPE public.account_status AS ENUM (
      'pending_verification',
      'active',
      'suspended',
      'deactivated',
      'deletion_requested',
      'anonymized'
    );
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'report_status') THEN
    CREATE TYPE public.report_status AS ENUM (
      'submitted',
      'under_review',
      'verified',
      'rejected',
      'duplicate',
      'assigned',
      'in_progress',
      'cleanup_submitted',
      'awaiting_verification',
      'rework_required',
      'resolved',
      'reopened'
    );
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'report_priority') THEN
    CREATE TYPE public.report_priority AS ENUM (
      'low',
      'medium',
      'high',
      'critical'
    );
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'location_source_type') THEN
    CREATE TYPE public.location_source_type AS ENUM (
      'gps',
      'network',
      'manual_pin',
      'admin_corrected'
    );
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'boundary_status_type') THEN
    CREATE TYPE public.boundary_status_type AS ENUM (
      'unconfirmed',
      'pending_verification',
      'verified_official'
    );
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'assignment_status_type') THEN
    CREATE TYPE public.assignment_status_type AS ENUM (
      'active',
      'in_progress',
      'completed_pending_review',
      'rework_required',
      'verified_resolved',
      'revoked',
      'reassigned'
    );
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'notification_channel') THEN
    CREATE TYPE public.notification_channel AS ENUM (
      'in_app',
      'email',
      'apns',
      'unified_push'
    );
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'outbox_status') THEN
    CREATE TYPE public.outbox_status AS ENUM (
      'pending',
      'processing',
      'delivered',
      'failed',
      'dead_letter'
    );
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'media_upload_status') THEN
    CREATE TYPE public.media_upload_status AS ENUM (
      'pending_upload',
      'uploaded',
      'validated',
      'rejected'
    );
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'evidence_phase_type') THEN
    CREATE TYPE public.evidence_phase_type AS ENUM (
      'before',
      'during',
      'after',
      'rework_after'
    );
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'sync_operation_status') THEN
    CREATE TYPE public.sync_operation_status AS ENUM (
      'accepted',
      'duplicate_noop',
      'rejected_stale_assignment',
      'rejected_conflict',
      'rejected_unauthorized',
      'failed'
    );
  END IF;
END
$$;

CREATE OR REPLACE FUNCTION private.set_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;
