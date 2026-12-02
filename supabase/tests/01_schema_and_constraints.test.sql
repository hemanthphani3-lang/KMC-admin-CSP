-- pgTAP Suite 01: Schema, Constraints, Spatial Indexes & Append-Only Audit Integrity
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap;
SELECT plan(10);

SELECT has_table('public', 'profiles', 'profiles table exists');
SELECT has_table('public', 'user_roles', 'user_roles table exists');
SELECT has_table('public', 'waste_reports', 'waste_reports table exists');
SELECT has_table('public', 'assignments', 'assignments table exists');
SELECT has_table('public', 'notification_outbox', 'notification_outbox table exists');
SELECT has_table('public', 'audit_logs', 'audit_logs table exists');
SELECT has_table('public', 'sync_operations', 'sync_operations table exists');

SELECT has_index('public', 'waste_reports', 'idx_waste_reports_current_loc_gist', 'waste_reports has GiST spatial index');
SELECT has_index('public', 'assignments', 'uq_assignments_current_report', 'assignments enforces single active assignment per report');

-- Append-only guard test on audit_logs
INSERT INTO public.audit_logs (action, resource_type, resource_id, outcome)
VALUES ('pgtap_seed_audit', 'system', '000', 'success');

SELECT throws_ok(
  $$ DELETE FROM public.audit_logs WHERE action = 'pgtap_seed_audit' $$,
  '42501',
  NULL,
  'audit_logs prohibits DELETE via trigger'
);

SELECT * FROM finish();
ROLLBACK;
