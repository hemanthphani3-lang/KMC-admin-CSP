# Supabase Migrations & Rollback Strategy

Migrations in `supabase/migrations/` execute in strict timestamp order:

1. `202612010001_extensions_and_enums.sql` — Extensions (`pgcrypto`, `postgis`), `private` schema, canonical enums, `updated_at` trigger function.
2. `202612010002_identity_and_geography.sql` — `profiles`, `wards`, `ward_boundary_versions`, `localities`, `sanitation_teams`, `user_roles`, `team_members`, `staff_invitations`.
3. `202612010003_complaints_and_media.sql` — `waste_categories`, `service_targets`, `waste_reports`, `report_media`, `report_location_history`, `report_status_history`, `report_events`, `report_duplicates`.
4. `202612010004_workforce_and_evidence.sql` — `assignments`, `assignment_history`, `task_checklists`, `task_evidence`, `cleanup_verifications`.
5. `202612010005_notifications_security_ops_sync.sql` — Notifications, security audit/DSR, operations, and sync tables.
6. `202612010006_security_helpers_and_triggers.sql` — `private.*` RLS helper functions, append-only audit guards, safe `auth.users` profile sync trigger.
7. `202612010007_state_machine_and_domain_rpcs.sql` — Server-side 12-status state machine, spatial lookup, assignments, offline sync RPC, sanitized public map, and operational KPI RPCs.
8. `202612010008_storage_buckets_and_rls.sql` — Private Storage buckets (`report-media-private`, `task-evidence-private`) and table/storage RLS policies.
9. `202612010009_scheduled_jobs_and_maintenance.sql` — Outbox claiming (`FOR UPDATE SKIP LOCKED`) and idempotent maintenance cycle RPCs.

## Rollback Policy

- In Staging/Production, take an automated DB snapshot immediately prior to applying any migration.
- Never delete or edit an already-applied production migration; author a forward compensating migration (or restore from PITR/snapshot for catastrophic DDL failures per `docs/operations/backup-and-recovery.md`).
- Verify every schema migration locally from scratch via `supabase db reset && supabase test db`.
