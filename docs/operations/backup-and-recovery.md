# Backup, Media Archival & Disaster Recovery Plan

> **Core Rule**: A backup strategy is unproven until an isolated restoration test succeeds end-to-end.

## 1. Scope & Separation

Database state and Storage media objects are backed up **independently**:

1. **PostgreSQL + PostGIS Database**:
   - **Production**: Supabase Point-in-Time Recovery (PITR) + automated daily encrypted logical snapshots (`pg_dump --format=custom --no-owner`).
   - **Retention**: Daily backups retained >= 30 days; pre-migration snapshots retained before every production DDL change.
   - **Critical Coverage**: Schema, PostGIS spatial columns, `waste_reports`, `report_status_history`, `assignments`, `audit_logs`, `notification_outbox`, `auth.users` / `profiles`.
2. **Private Supabase Storage Buckets (`report-media-private`, `task-evidence-private`)**:
   - Independent scheduled object sync to an encrypted secondary object-storage archive bucket/vault (`rclone` / S3 cross-region replication) keyed by object path + SHA-256 manifest.
   - Logical database references (`report_media.storage_path`, `task_evidence.storage_path`) are reconciled against backed-up objects during verification drills.

## 2. Recovery Objectives (Initial Target Pending KMC Confirmation)

- **RPO (Recovery Point Objective)**: <= 15 minutes with PITR enabled (<= 24 hours on daily snapshot tier).
- **RTO (Recovery Time Objective)**: <= 2 hours for full DB + Edge Function + Media bucket restoration.

## 3. Mandatory Quarterly Restoration Verification Drill

Never assume backups work without restoring them:
1. Provision an isolated clean PostgreSQL + PostGIS container or scratch staging database.
2. Restore the latest encrypted `pg_dump` / PITR snapshot.
3. Restore Storage media archive to an isolated test bucket.
4. Execute automated integrity checks:
   - Row-count parity against baseline audit checkpoints (`waste_reports`, `report_status_history`, `audit_logs`).
   - Spatial index validity (`REINDEX` / `ST_IsValid` check on `wards.boundary_geom` and `waste_reports.current_location`).
   - Sample `report_media` and `task_evidence` signed URL fetch & `sha256_hash` verification against restored Storage objects.
   - Run `pgTAP` authorization sanity check on restored database.
5. Record measured restore duration, checksum pass/fail, and sign-off inside `docs/operations/` drill logs.
