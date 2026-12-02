# Database Entity-Relationship Diagram (ERD) — KMC Clean City

PostgreSQL 16 + PostGIS 3.x serves as the single authoritative source of truth. All tables live in the `public` schema with Row Level Security (RLS) enabled on every domain table, while internal security helper functions live in a restricted `private` schema.

## 1. Core Domain ERD

```mermaid
erDiagram
    profiles ||--o{ user_roles : "holds"
    profiles ||--o{ staff_invitations : "invites_or_accepts"
    wards ||--o{ ward_boundary_versions : "versioned_by"
    wards ||--o{ localities : "contains"
    wards ||--o{ user_roles : "scopes"
    wards ||--o{ sanitation_teams : "hosts"

    profiles ||--o{ waste_reports : "submits"
    waste_categories ||--o{ waste_reports : "classifies"
    waste_categories ||--o{ service_targets : "configures_sla"
    wards ||--o{ waste_reports : "geographically_contains"
    localities ||--o{ waste_reports : "locates"

    waste_reports ||--o{ report_media : "has_media"
    waste_reports ||--o{ report_location_history : "tracks_locations"
    waste_reports ||--o{ report_status_history : "tracks_states"
    waste_reports ||--o{ report_events : "records_timeline"
    waste_reports ||--o{ report_duplicates : "canonical_or_duplicate"
    waste_reports ||--o{ report_sla_events : "triggers_sla"

    sanitation_teams ||--o{ team_members : "includes"
    profiles ||--o{ team_members : "assigned_to_team"
    waste_reports ||--o{ assignments : "assigned_via"
    sanitation_teams ||--o{ assignments : "dispatched_to"
    profiles ||--o{ assignments : "worked_by"
    assignments ||--o{ assignment_history : "audits"

    assignments ||--o{ task_checklists : "requires"
    assignments ||--o{ task_evidence : "collects"
    assignments ||--o{ cleanup_verifications : "reviewed_in"

    profiles ||--o{ notifications : "receives"
    profiles ||--o{ notification_devices : "registers"
    profiles ||--o{ notification_outbox : "targets"
    notification_outbox ||--o{ notification_deliveries : "attempts"
    notification_devices ||--o{ notification_deliveries : "delivers_via"

    profiles ||--o{ audit_logs : "performs"
    profiles ||--o{ data_access_logs : "reads_exports"
    profiles ||--o{ consent_records : "consents"
    profiles ||--o{ data_subject_requests : "requests"

    profiles ||--o{ device_registrations : "owns_device"
    device_registrations ||--o{ sync_operations : "executes"
```

## 2. Domain Groupings & Relationship Notes

### Identity & Access Control
- **`profiles`**: 1-to-1 extension of `auth.users(id)` storing display metadata, employee identifier, locale preference (`en`/`te`), and `account_status`. Never stores authoritative role privileges inside client-editable fields.
- **`user_roles`**: Many-to-one with `profiles`, allowing explicit role scoping (`ward_id` for `ward_officer`/`supervisor`/`sanitation_worker`, `team_id` for team-bound staff), temporal activation (`is_active`, `revoked_at`), and complete auditability (`granted_by`, `revoked_by`).
- **`staff_invitations`**: Pre-provisioning ledger created only by authorized admins (`super_admin`, `commissioner`, `sanitation_officer`). Captures intended role, ward, team, employee ID, hashed token, and expiry timestamp. Acceptance atomically binds the verified account to `profiles` and `user_roles`.

### Geography & Spatial Truth
- **`wards` & `ward_boundary_versions`**: PostGIS `geometry(MultiPolygon, 4326)` boundaries with GiST spatial indexes. Every ward and boundary version explicitly tracks `geography_source`, `boundary_status` (`unconfirmed`, `pending_verification`, `verified_official`), and `is_authoritative`.
- **`localities`**: Sub-ward areas (`ward_id` FK) with optional centroid `geometry(Point, 4326)` and authoritative verification flag.

### Complaints & Provenance
- **`waste_reports`**: Central entity enforcing `(reporter_id, idempotency_key)` uniqueness, `original_location` (immutable post-creation), `current_location` (latest verified pin), `location_accuracy_m`, `location_source`, `geography_confirmed`, `out_of_jurisdiction`, and `version` for optimistic locking.
- **`report_location_history`**: Append-only trail of every submitted or corrected coordinate, preserving accuracy, source, and actor.
- **`report_status_history`**: Append-only state transition ledger linked to `waste_reports.version`, recording `from_status`, `to_status`, `changed_by`, `actor_role`, and mandatory reasons.
- **`report_duplicates`**: Explicitly links duplicate reports (`duplicate_report_id` unique) to `canonical_report_id`. Duplicates are never auto-deleted.

### Workforce, Evidence & Verification
- **`sanitation_teams` & `team_members`**: Separates ward-level team definitions from member assignments so worker transfers preserve historical `assignments` integrity.
- **`assignments` & `assignment_history`**: Partial unique index enforces at most one `is_current = true` active assignment per `waste_report`.
- **`task_checklists`, `task_evidence`, `cleanup_verifications`**: Enforces that sanitation workers upload before/after evidence and complete checklists before `cleanup_submitted -> awaiting_verification`, and prevents workers from resolving their own work.

### Outbox, Security, Operations & Offline Sync
- **`notification_outbox` & `notification_deliveries`**: Guarantees atomic enqueueing within domain transactions and idempotent multi-channel dispatch (`in_app`, `email`, `apns`, `unified_push`).
- **`audit_logs` & `data_access_logs`**: Append-only security logs capturing privileged changes, state rejections, exports, and signed media access.
- **`sync_operations` & `device_registrations`**: Idempotency ledger keyed by `(user_id, client_operation_id)` plus device clock-skew monitoring and explicit stale-assignment rejection codes.
