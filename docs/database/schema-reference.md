# Database Schema Reference — KMC Clean City

All tables use PostgreSQL `uuid` primary keys (`gen_random_uuid()`), `timestamptz` UTC timestamps, PostGIS `SRID 4326` (WGS 84) geometries with GiST indexes, and explicit `CHECK` / `FOREIGN KEY` constraints.

## 1. PostgreSQL Enums (`public`)

| Enum Name | Values |
| :--- | :--- |
| `app_role` | `super_admin`, `commissioner`, `sanitation_officer`, `ward_officer`, `supervisor`, `sanitation_worker`, `citizen` |
| `account_status` | `pending_verification`, `active`, `suspended`, `deactivated`, `deletion_requested`, `anonymized` |
| `report_status` | `submitted`, `under_review`, `verified`, `rejected`, `duplicate`, `assigned`, `in_progress`, `cleanup_submitted`, `awaiting_verification`, `rework_required`, `resolved`, `reopened` |
| `report_priority` | `low`, `medium`, `high`, `critical` |
| `location_source_type` | `gps`, `network`, `manual_pin`, `admin_corrected` |
| `boundary_status_type` | `unconfirmed`, `pending_verification`, `verified_official` |
| `assignment_status_type` | `active`, `in_progress`, `completed_pending_review`, `rework_required`, `verified_resolved`, `revoked`, `reassigned` |
| `notification_channel` | `in_app`, `email`, `apns`, `unified_push` |
| `outbox_status` | `pending`, `processing`, `delivered`, `failed`, `dead_letter` |

---

## 2. Table Reference by Domain

### Domain 1: Identity
1. **`profiles`**
   - `id UUID PK REFERENCES auth.users(id) ON DELETE CASCADE`
   - `full_name TEXT NOT NULL`, `email TEXT NOT NULL UNIQUE`, `phone TEXT`, `employee_id TEXT UNIQUE`
   - `account_status account_status NOT NULL DEFAULT 'pending_verification'`
   - `preferred_locale TEXT NOT NULL DEFAULT 'en' CHECK (preferred_locale IN ('en','te'))`
   - `suspension_reason TEXT`, `suspended_at TIMESTAMPTZ`, `suspended_by UUID REFERENCES profiles(id)`
   - `deleted_at TIMESTAMPTZ`, `created_at TIMESTAMPTZ NOT NULL DEFAULT now()`, `updated_at TIMESTAMPTZ NOT NULL DEFAULT now()`, `version INT NOT NULL DEFAULT 1`
2. **`user_roles`**
   - `id UUID PK`, `user_id UUID NOT NULL REFERENCES profiles(id)`, `role app_role NOT NULL`
   - `ward_id UUID REFERENCES wards(id)`, `team_id UUID REFERENCES sanitation_teams(id)`
   - `is_active BOOLEAN NOT NULL DEFAULT true`
   - `granted_by UUID REFERENCES profiles(id)`, `granted_at TIMESTAMPTZ NOT NULL DEFAULT now()`, `revoked_by UUID REFERENCES profiles(id)`, `revoked_at TIMESTAMPTZ`, `revoke_reason TEXT`
   - Unique active role constraint: `UNIQUE (user_id, role, ward_id, team_id)` (handled cleanly via `COALESCE` expression index for null ward/team).
3. **`staff_invitations`**
   - `id UUID PK`, `full_name TEXT NOT NULL`, `email TEXT NOT NULL`, `phone TEXT NOT NULL`, `employee_id TEXT NOT NULL`
   - `role app_role NOT NULL CHECK (role IN ('commissioner','sanitation_officer','ward_officer','supervisor','sanitation_worker','super_admin'))`
   - `assigned_ward_id UUID REFERENCES wards(id)`, `assigned_team_id UUID REFERENCES sanitation_teams(id)`
   - `status TEXT NOT NULL CHECK (status IN ('pending','accepted','expired','cancelled','revoked'))`
   - `token_hash TEXT NOT NULL UNIQUE`, `invited_by UUID NOT NULL REFERENCES profiles(id)`, `accepted_by_user_id UUID REFERENCES profiles(id)`
   - `expires_at TIMESTAMPTZ NOT NULL`, `accepted_at TIMESTAMPTZ`, `cancelled_at TIMESTAMPTZ`, `cancelled_by UUID REFERENCES profiles(id)`, `resend_count INT NOT NULL DEFAULT 0`, `last_sent_at TIMESTAMPTZ`

### Domain 2: Geography
4. **`wards`**
   - `id UUID PK`, `ward_code TEXT NOT NULL UNIQUE`, `ward_name_en TEXT NOT NULL`, `ward_name_te TEXT`
   - `zone_name TEXT`, `boundary_geom geometry(MultiPolygon, 4326)`, `centroid_geom geometry(Point, 4326)`
   - `geography_source TEXT NOT NULL DEFAULT 'unverified_placeholder'`, `boundary_status boundary_status_type NOT NULL DEFAULT 'unconfirmed'`, `is_authoritative BOOLEAN NOT NULL DEFAULT false`, `is_active BOOLEAN NOT NULL DEFAULT true`
   - `active_boundary_version_id UUID`, `version INT NOT NULL DEFAULT 1`, `created_at`, `updated_at`
   - Indexes: `GIST (boundary_geom)`, `GIST (centroid_geom)`.
5. **`ward_boundary_versions`**
   - `id UUID PK`, `ward_id UUID NOT NULL REFERENCES wards(id)`, `version_number INT NOT NULL`
   - `boundary_geom geometry(MultiPolygon, 4326) NOT NULL`, `geography_source TEXT NOT NULL`, `source_reference TEXT`
   - `boundary_status boundary_status_type NOT NULL DEFAULT 'unconfirmed'`, `is_authoritative BOOLEAN NOT NULL DEFAULT false`
   - `imported_by UUID REFERENCES profiles(id)`, `verified_by UUID REFERENCES profiles(id)`, `verified_at TIMESTAMPTZ`, `effective_from TIMESTAMPTZ`, `effective_to TIMESTAMPTZ`, `notes TEXT`, `created_at`
   - Constraint: `UNIQUE (ward_id, version_number)`.
6. **`localities`**
   - `id UUID PK`, `ward_id UUID NOT NULL REFERENCES wards(id)`, `locality_code TEXT`, `locality_name_en TEXT NOT NULL`, `locality_name_te TEXT`
   - `centroid_geom geometry(Point, 4326)`, `geography_source TEXT NOT NULL DEFAULT 'unverified_placeholder'`, `is_authoritative BOOLEAN NOT NULL DEFAULT false`, `is_active BOOLEAN NOT NULL DEFAULT true`, `created_at`, `updated_at`
   - Index: `GIST (centroid_geom)`.
7. **`geography_sources` & `geography_approvals`** (added in migration `202612020015`)
   - See [Municipal Geography Database Schema & RLS](../municipal-geography/database-schema-and-rls.md) for the `boundary_verification_status` 8-state enum, `KMC_W01..KMC_W66` register extensions on `wards` / `ward_boundary_versions`, immutable transition audit log, and PostGIS governance RPCs.

### Domain 3: Operations Reference (`waste_categories`, `service_targets`)
7. **`waste_categories`**
   - `id UUID PK`, `code TEXT NOT NULL UNIQUE`, `name_en TEXT NOT NULL`, `name_te TEXT NOT NULL`, `description_en TEXT`, `default_priority report_priority NOT NULL DEFAULT 'medium'`, `requires_photo BOOLEAN NOT NULL DEFAULT true`, `is_active BOOLEAN NOT NULL DEFAULT true`, `sort_order INT NOT NULL DEFAULT 0`
8. **`service_targets`**
   - `id UUID PK`, `category_id UUID REFERENCES waste_categories(id)`, `priority report_priority NOT NULL`
   - `triage_sla_minutes INT NOT NULL CHECK (triage_sla_minutes > 0)`, `assignment_sla_minutes INT NOT NULL CHECK (assignment_sla_minutes > 0)`, `resolution_sla_minutes INT NOT NULL CHECK (resolution_sla_minutes > 0)`, `verification_sla_minutes INT NOT NULL CHECK (verification_sla_minutes > 0)`
   - `reopen_window_days INT NOT NULL DEFAULT 7 CHECK (reopen_window_days >= 1)`, `escalation_after_minutes INT NOT NULL CHECK (escalation_after_minutes > 0)`
   - `is_active BOOLEAN NOT NULL DEFAULT true`, `effective_from TIMESTAMPTZ NOT NULL DEFAULT now()`, `effective_to TIMESTAMPTZ`, `created_by UUID REFERENCES profiles(id)`

### Domain 4: Complaints
9. **`waste_reports`**
   - `id UUID PK`, `tracking_number TEXT NOT NULL UNIQUE`, `idempotency_key UUID NOT NULL`, `reporter_id UUID NOT NULL REFERENCES profiles(id)`
   - `category_id UUID NOT NULL REFERENCES waste_categories(id)`, `status report_status NOT NULL DEFAULT 'submitted'`, `priority report_priority NOT NULL DEFAULT 'medium'`
   - `description TEXT CHECK (char_length(description) <= 2000)`, `landmark_text TEXT CHECK (char_length(landmark_text) <= 250)`
   - `original_location geometry(Point, 4326) NOT NULL`, `current_location geometry(Point, 4326) NOT NULL`
   - `location_accuracy_m NUMERIC(8,2) CHECK (location_accuracy_m >= 0)`, `location_source location_source_type NOT NULL`
   - `ward_id UUID REFERENCES wards(id)`, `locality_id UUID REFERENCES localities(id)`, `geography_confirmed BOOLEAN NOT NULL DEFAULT false`, `out_of_jurisdiction BOOLEAN NOT NULL DEFAULT false`
   - `canonical_report_id UUID REFERENCES waste_reports(id)`, `reopen_count INT NOT NULL DEFAULT 0`, `rework_count INT NOT NULL DEFAULT 0`
   - `sla_due_at TIMESTAMPTZ`, `submitted_at TIMESTAMPTZ NOT NULL DEFAULT now()`, `verified_at TIMESTAMPTZ`, `assigned_at TIMESTAMPTZ`, `resolved_at TIMESTAMPTZ`, `soft_deleted_at TIMESTAMPTZ`, `version INT NOT NULL DEFAULT 1`
   - Constraints & Indexes: `UNIQUE (reporter_id, idempotency_key)`, `GIST (current_location)`, `GIST (original_location)`, btree `(ward_id, status, submitted_at DESC)`.
10. **`report_media`**
    - `id UUID PK`, `report_id UUID NOT NULL REFERENCES waste_reports(id)`, `uploaded_by UUID NOT NULL REFERENCES profiles(id)`, `storage_bucket TEXT NOT NULL`, `storage_path TEXT NOT NULL UNIQUE`
    - `mime_type TEXT NOT NULL CHECK (mime_type IN ('image/jpeg','image/png','image/webp'))`, `byte_size BIGINT NOT NULL CHECK (byte_size > 0 AND byte_size <= 5242880)`
    - `sha256_hash TEXT`, `perceptual_hash TEXT`, `width_px INT`, `height_px INT`, `exif_stripped BOOLEAN NOT NULL DEFAULT false`
    - `media_role TEXT NOT NULL CHECK (media_role IN ('initial_report','reopen_evidence','supplemental'))`, `is_suspicious_reuse BOOLEAN NOT NULL DEFAULT false`, `upload_status TEXT NOT NULL CHECK (upload_status IN ('pending_upload','uploaded','validated','rejected'))`
11. **`report_location_history`**
    - `id UUID PK`, `report_id UUID NOT NULL REFERENCES waste_reports(id)`, `changed_by UUID NOT NULL REFERENCES profiles(id)`
    - `location geometry(Point, 4326) NOT NULL`, `location_accuracy_m NUMERIC(8,2)`, `location_source location_source_type NOT NULL`, `ward_id UUID REFERENCES wards(id)`, `geography_confirmed BOOLEAN NOT NULL DEFAULT false`, `change_reason TEXT`, `recorded_at TIMESTAMPTZ NOT NULL DEFAULT now()`
12. **`report_status_history`**
    - `id UUID PK`, `report_id UUID NOT NULL REFERENCES waste_reports(id)`, `from_status report_status`, `to_status report_status NOT NULL`, `changed_by UUID NOT NULL REFERENCES profiles(id)`, `actor_role app_role NOT NULL`, `reason_code TEXT`, `reason_text TEXT`, `metadata JSONB NOT NULL DEFAULT '{}'::jsonb`, `report_version INT NOT NULL`, `created_at TIMESTAMPTZ NOT NULL DEFAULT now()`
13. **`report_events`**
    - `id UUID PK`, `report_id UUID NOT NULL REFERENCES waste_reports(id)`, `event_type TEXT NOT NULL`, `actor_id UUID REFERENCES profiles(id)`, `actor_role app_role`, `summary TEXT NOT NULL`, `reference_table TEXT`, `reference_id UUID`, `is_citizen_visible BOOLEAN NOT NULL DEFAULT false`, `created_at TIMESTAMPTZ NOT NULL DEFAULT now()`
14. **`report_duplicates`**
    - `id UUID PK`, `duplicate_report_id UUID NOT NULL UNIQUE REFERENCES waste_reports(id)`, `canonical_report_id UUID NOT NULL REFERENCES waste_reports(id) CHECK (duplicate_report_id <> canonical_report_id)`
    - `match_source TEXT NOT NULL CHECK (match_source IN ('spatial_proximity','image_similarity','officer_review'))`, `distance_meters NUMERIC(10,2)`, `similarity_score NUMERIC(5,4)`, `status TEXT NOT NULL CHECK (status IN ('candidate','confirmed','dismissed'))`, `reviewed_by UUID REFERENCES profiles(id)`, `review_notes TEXT`, `reviewed_at TIMESTAMPTZ`

### Domain 5: Workforce
15. **`sanitation_teams`** — `id`, `team_code UNIQUE`, `team_name`, `ward_id FK`, `supervisor_id FK`, `is_active`, `version`, timestamps.
16. **`team_members`** — `id`, `team_id FK`, `user_id FK`, `member_role CHECK IN ('supervisor','sanitation_worker')`, `is_active`, `joined_at`, `left_at`, `assigned_by FK`.
17. **`assignments`** — `id`, `report_id FK`, `team_id FK`, `assigned_worker_id FK`, `supervisor_id FK`, `assigned_by FK`, `status assignment_status_type`, `priority report_priority`, `instructions`, `due_at`, `started_at`, `submitted_at`, `revoked_at`, `revoked_reason`, `is_current BOOLEAN NOT NULL DEFAULT true`, `version INT NOT NULL DEFAULT 1`. Partial unique index: `UNIQUE (report_id) WHERE is_current = true`.
18. **`assignment_history`** — `id`, `assignment_id FK`, `report_id FK`, `action`, `previous_worker_id`, `new_worker_id`, `previous_team_id`, `new_team_id`, `actor_id FK`, `reason`, `assignment_version`, `created_at`.

### Domain 6: Evidence & Verification
19. **`task_checklists`** — `id`, `assignment_id FK`, `report_id FK`, `step_code`, `step_label_en`, `step_label_te`, `is_required`, `is_completed`, `completed_by FK`, `completed_at`, `notes`.
20. **`task_evidence`** — `id`, `assignment_id FK`, `report_id FK`, `submitted_by FK`, `evidence_phase CHECK IN ('before','during','after','rework_after')`, `storage_bucket`, `storage_path UNIQUE`, `mime_type`, `byte_size`, `sha256_hash`, `captured_location geometry(Point,4326)`, `captured_accuracy_m`, `device_captured_at`, `server_received_at`, `client_action_id`, `upload_status`.
21. **`cleanup_verifications`** — `id`, `assignment_id FK`, `report_id FK`, `submitted_by FK`, `submission_notes`, `submitted_at`, `verifier_id FK`, `decision CHECK IN ('pending','approved','rework_required')`, `decision_reason`, `checklist_verified`, `evidence_verified`, `verified_at`.

### Domain 7: Notifications
22. **`notifications`** — `id`, `recipient_id FK`, `report_id FK`, `notification_type`, `title_en`, `body_en`, `title_te`, `body_te`, `action_route`, `is_read`, `read_at`, `created_at`.
23. **`notification_devices`** — `id`, `user_id FK`, `app_kind`, `platform`, `transport`, `endpoint_or_token`, `vapid_p256dh`, `vapid_auth`, `device_installation_id`, `is_active`, `last_seen_at`.
24. **`notification_outbox`** — `id`, `event_id`, `dedupe_key UNIQUE`, `recipient_id FK`, `channel notification_channel`, `template_key`, `payload JSONB`, `status outbox_status`, `retry_count`, `max_retries`, `next_attempt_at`, `last_attempt_at`, `locked_at`, `locked_by`.
25. **`notification_deliveries`** — `id`, `outbox_id FK`, `event_id`, `recipient_id FK`, `channel`, `device_id FK`, `delivery_state`, `attempt_number`, `provider_name`, `provider_message_id`, `provider_response JSONB`, `failure_reason`, `attempted_at`, `delivered_at`.

### Domain 8: Security & Compliance
26. **`audit_logs`** — `id`, `request_id`, `actor_id FK`, `actor_role`, `action`, `resource_type`, `resource_id`, `outcome`, `ip_address`, `user_agent`, `before_state JSONB`, `after_state JSONB`, `metadata JSONB`, `created_at`.
27. **`data_access_logs`** — `id`, `request_id`, `actor_id FK`, `actor_role`, `access_kind`, `resource_scope`, `record_count`, `filter_criteria JSONB`, `purpose_reason`, `created_at`.
28. **`consent_records`** — `id`, `user_id FK`, `consent_type`, `policy_version`, `granted`, `granted_at`, `withdrawn_at`, `locale`.
29. **`data_subject_requests`** — `id`, `user_id FK`, `request_type`, `status`, `reason`, `reviewed_by FK`, `resolution_notes`, `requested_at`, `completed_at`.

### Domain 9: Operations
30. **`system_incidents`** — `id`, `incident_code UNIQUE`, `severity`, `component`, `title`, `description`, `status`, `opened_by FK`, `resolved_by FK`, `opened_at`, `resolved_at`.
31. **`job_execution_logs`** — `id`, `job_name`, `run_key UNIQUE`, `status`, `records_processed`, `records_failed`, `error_message`, `metadata JSONB`, `started_at`, `finished_at`.
32. **`report_sla_events`** — `id`, `report_id FK`, `assignment_id FK`, `sla_stage`, `event_kind`, `due_at`, `triggered_at`, `escalated_to_role`, `escalated_to_user_id FK`, `dedupe_key UNIQUE`.
33. **`configuration_history`** — `id`, `config_key`, `previous_value JSONB`, `new_value JSONB`, `change_reason`, `changed_by FK`, `changed_at`.

### Domain 10: Synchronization
34. **`device_registrations`** — `id`, `user_id FK`, `app_kind`, `device_installation_id`, `device_model`, `os_version`, `app_version`, `last_sync_at`, `last_server_clock_offset_ms`, `is_revoked`, `revoked_at`, `UNIQUE (user_id, app_kind, device_installation_id)`.
35. **`sync_operations`** — `id`, `user_id FK`, `device_registration_id FK`, `client_operation_id`, `operation_type`, `target_table`, `target_id`, `expected_version`, `status`, `server_message`, `client_timestamp`, `server_received_at`, `UNIQUE (user_id, client_operation_id)`.
