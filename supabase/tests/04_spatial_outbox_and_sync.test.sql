-- pgTAP Suite 04: PostGIS Lookup, Offline Stale-Assignment Sync, Worker Self-Resolution Block, Outbox & Idempotent Maintenance
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap;
SELECT plan(9);

INSERT INTO auth.users (id, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, aud, role)
VALUES
  ('77777777-0000-4000-8000-000000000001', 'cit_sync@test.local', now(), '{}'::jsonb, '{"full_name":"Citizen Sync"}'::jsonb, 'authenticated', 'authenticated'),
  ('77777777-0000-4000-8000-000000000002', 'off_sync@test.local', now(), '{"provisioning_mode":"staff_invite"}'::jsonb, '{"full_name":"Officer Sync"}'::jsonb, 'authenticated', 'authenticated'),
  ('77777777-0000-4000-8000-000000000003', 'sup_sync@test.local', now(), '{"provisioning_mode":"staff_invite"}'::jsonb, '{"full_name":"Supervisor Sync"}'::jsonb, 'authenticated', 'authenticated'),
  ('77777777-0000-4000-8000-000000000004', 'w1_sync@test.local', now(), '{"provisioning_mode":"staff_invite"}'::jsonb, '{"full_name":"Worker One Sync"}'::jsonb, 'authenticated', 'authenticated'),
  ('77777777-0000-4000-8000-000000000005', 'w2_sync@test.local', now(), '{"provisioning_mode":"staff_invite"}'::jsonb, '{"full_name":"Worker Two Sync"}'::jsonb, 'authenticated', 'authenticated');

INSERT INTO public.wards (id, ward_code, ward_name_en, boundary_geom, geography_source, boundary_status, is_authoritative)
VALUES (
  '88888888-0000-4000-8000-000000000001',
  'SYNC_W1',
  'Sync Ward 1',
  ST_Multi(ST_GeomFromText('POLYGON((82.22 16.96, 82.24 16.96, 82.24 16.98, 82.22 16.98, 82.22 16.96))', 4326)),
  'pgtap', 'unconfirmed', false
) ON CONFLICT (ward_code) DO NOTHING;

INSERT INTO public.waste_categories (id, code, name_en, name_te)
VALUES ('99999999-0000-4000-8000-000000000001', 'SYNC_CAT', 'Sync Cat', 'సింక్')
ON CONFLICT (code) DO NOTHING;

INSERT INTO public.user_roles (user_id, role, ward_id)
VALUES
  ('77777777-0000-4000-8000-000000000002', 'ward_officer', (SELECT id FROM public.wards WHERE ward_code = 'SYNC_W1')),
  ('77777777-0000-4000-8000-000000000003', 'supervisor', (SELECT id FROM public.wards WHERE ward_code = 'SYNC_W1')),
  ('77777777-0000-4000-8000-000000000004', 'sanitation_worker', (SELECT id FROM public.wards WHERE ward_code = 'SYNC_W1')),
  ('77777777-0000-4000-8000-000000000005', 'sanitation_worker', (SELECT id FROM public.wards WHERE ward_code = 'SYNC_W1'));

-- Out of jurisdiction spatial lookup check
SELECT is(
  (SELECT out_of_jurisdiction FROM public.lookup_ward_for_point(10.0, 75.0)),
  true,
  'Coordinates outside all polygons are marked out_of_jurisdiction'
);

-- Unconfirmed boundary sets geography_confirmed = false
SELECT is(
  (SELECT geography_confirmed FROM public.lookup_ward_for_point(16.97, 82.23)),
  false,
  'Unconfirmed boundary keeps geography_confirmed = false'
);

-- Create report as citizen -> verify & assign to Worker One as Officer
SELECT set_config('request.jwt.claims', '{"sub":"77777777-0000-4000-8000-000000000001","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;
SELECT public.create_citizen_report(
  'abababab-0000-4000-8000-000000000001'::uuid,
  (SELECT id FROM public.waste_categories WHERE code = 'SYNC_CAT'),
  'Sync test waste', NULL, 16.97, 82.23, 16.97, 82.23, 5.0, 'gps', '[]'::jsonb
);

SELECT set_config('request.jwt.claims', '{"sub":"77777777-0000-4000-8000-000000000002","role":"authenticated"}', true);
SELECT public.transition_waste_report((SELECT id FROM public.waste_reports WHERE idempotency_key = 'abababab-0000-4000-8000-000000000001'), 'under_review', 1);
SELECT public.transition_waste_report((SELECT id FROM public.waste_reports WHERE idempotency_key = 'abababab-0000-4000-8000-000000000001'), 'verified', 2);
SELECT public.assign_waste_report(
  (SELECT id FROM public.waste_reports WHERE idempotency_key = 'abababab-0000-4000-8000-000000000001'),
  3, NULL, '77777777-0000-4000-8000-000000000004'::uuid, '77777777-0000-4000-8000-000000000003'::uuid, 'medium', 'Initial assign'
);

-- Capture Worker One assignment_id, then officer reassigns to Worker Two while Worker One is offline!
SELECT set_config('request.jwt.claims', '{"sub":"77777777-0000-4000-8000-000000000002","role":"authenticated"}', true);
WITH old_assign AS (
  SELECT active_assignment_id AS id FROM public.waste_reports WHERE idempotency_key = 'abababab-0000-4000-8000-000000000001'
)
SELECT public.assign_waste_report(
  (SELECT id FROM public.waste_reports WHERE idempotency_key = 'abababab-0000-4000-8000-000000000001'),
  4, NULL, '77777777-0000-4000-8000-000000000005'::uuid, '77777777-0000-4000-8000-000000000003'::uuid, 'medium', 'Reassigned to W2'
);

-- Worker One tries syncing stale old assignment -> must return rejected_stale_assignment
SELECT set_config('request.jwt.claims', '{"sub":"77777777-0000-4000-8000-000000000004","role":"authenticated"}', true);
SELECT is(
  (SELECT sync_status::text FROM public.sync_staff_operation_tx(
    'cdcdcdcd-0000-4000-8000-000000000001'::uuid,
    'w1-device',
    'start_assignment',
    (SELECT id FROM public.assignments WHERE assigned_worker_id = '77777777-0000-4000-8000-000000000004' LIMIT 1),
    (SELECT id FROM public.waste_reports WHERE idempotency_key = 'abababab-0000-4000-8000-000000000001'),
    1,
    now(),
    'Offline stale attempt'
  )),
  'rejected_stale_assignment',
  'Stale reassigned task is rejected cleanly on sync'
);

-- Worker Two starts active assignment, completes checklist, uploads before & after evidence, submits cleanup
SELECT set_config('request.jwt.claims', '{"sub":"77777777-0000-4000-8000-000000000005","role":"authenticated"}', true);
SELECT is(
  (SELECT sync_status::text FROM public.sync_staff_operation_tx(
    'cdcdcdcd-0000-4000-8000-000000000002'::uuid,
    'w2-device',
    'start_assignment',
    (SELECT active_assignment_id FROM public.waste_reports WHERE idempotency_key = 'abababab-0000-4000-8000-000000000001'),
    (SELECT id FROM public.waste_reports WHERE idempotency_key = 'abababab-0000-4000-8000-000000000001'),
    1,
    now(),
    'W2 started'
  )),
  'accepted',
  'Active Worker Two starts assignment'
);

-- Replaying exact client_operation_id returns duplicate_noop
SELECT is(
  (SELECT sync_status::text FROM public.sync_staff_operation_tx(
    'cdcdcdcd-0000-4000-8000-000000000002'::uuid,
    'w2-device',
    'start_assignment',
    (SELECT active_assignment_id FROM public.waste_reports WHERE idempotency_key = 'abababab-0000-4000-8000-000000000001'),
    (SELECT id FROM public.waste_reports WHERE idempotency_key = 'abababab-0000-4000-8000-000000000001'),
    1,
    now(),
    'W2 started'
  )),
  'duplicate_noop',
  'Replaying same client_operation_id is idempotent duplicate_noop'
);

-- Complete checklist & upload before/after evidence
SELECT public.sync_staff_operation_tx(
  'cdcdcdcd-0000-4000-8000-000000000003'::uuid,
  'w2-device',
  'submit_checklist',
  (SELECT active_assignment_id FROM public.waste_reports WHERE idempotency_key = 'abababab-0000-4000-8000-000000000001'),
  (SELECT id FROM public.waste_reports WHERE idempotency_key = 'abababab-0000-4000-8000-000000000001'),
  2,
  now(),
  NULL,
  (SELECT jsonb_agg(jsonb_build_object('checklistId', id, 'isCompleted', true))
   FROM public.task_checklists
   WHERE assignment_id = (SELECT active_assignment_id FROM public.waste_reports WHERE idempotency_key = 'abababab-0000-4000-8000-000000000001'))
);

SELECT public.sync_staff_operation_tx(
  'cdcdcdcd-0000-4000-8000-000000000004'::uuid,
  'w2-device',
  'upload_evidence_meta',
  (SELECT active_assignment_id FROM public.waste_reports WHERE idempotency_key = 'abababab-0000-4000-8000-000000000001'),
  (SELECT id FROM public.waste_reports WHERE idempotency_key = 'abababab-0000-4000-8000-000000000001'),
  3,
  now(),
  NULL,
  '[]'::jsonb,
  jsonb_build_array(
    jsonb_build_object(
      'evidencePhase', 'before',
      'storagePath', '77777777-0000-4000-8000-000000000005/before.jpg',
      'mimeType', 'image/jpeg',
      'byteSize', 120000,
      'sha256Hash', repeat('a', 64),
      'deviceCapturedAt', now()
    ),
    jsonb_build_object(
      'evidencePhase', 'after',
      'storagePath', '77777777-0000-4000-8000-000000000005/after.jpg',
      'mimeType', 'image/jpeg',
      'byteSize', 125000,
      'sha256Hash', repeat('b', 64),
      'deviceCapturedAt', now()
    )
  )
);

SELECT is(
  (SELECT report_status::text FROM public.sync_staff_operation_tx(
    'cdcdcdcd-0000-4000-8000-000000000005'::uuid,
    'w2-device',
    'submit_cleanup',
    (SELECT active_assignment_id FROM public.waste_reports WHERE idempotency_key = 'abababab-0000-4000-8000-000000000001'),
    (SELECT id FROM public.waste_reports WHERE idempotency_key = 'abababab-0000-4000-8000-000000000001'),
    4,
    now(),
    'Site cleaned'
  )),
  'awaiting_verification',
  'Submit cleanup transitions through cleanup_submitted to awaiting_verification'
);

-- Worker Two CANNOT resolve own report
SELECT throws_ok(
  $$ SELECT * FROM public.transition_waste_report(
      (SELECT id FROM public.waste_reports WHERE idempotency_key = 'abababab-0000-4000-8000-000000000001'),
      'resolved'::public.report_status, 6
  ) $$,
  '42501', NULL,
  'Sanitation worker cannot resolve their own cleanup'
);

-- Supervisor verifies and resolves
SELECT set_config('request.jwt.claims', '{"sub":"77777777-0000-4000-8000-000000000003","role":"authenticated"}', true);
SELECT is(
  (SELECT to_status::text FROM public.transition_waste_report(
    (SELECT id FROM public.waste_reports WHERE idempotency_key = 'abababab-0000-4000-8000-000000000001'),
    'resolved'::public.report_status, 6, 'VERIFIED_CLEAN', 'Looks clean on inspection'
  )),
  'resolved',
  'Supervisor resolves verified cleanup'
);

-- Maintenance cycle idempotency check (as postgres / service_role)
RESET ROLE;
SELECT public.run_maintenance_cycle('pgtap-run-2026-12-01T18:00');
SELECT is(
  (SELECT job_status FROM public.run_maintenance_cycle('pgtap-run-2026-12-01T18:00')),
  'skipped_duplicate',
  'Repeated maintenance cycle with same run_key is idempotent'
);

SELECT * FROM finish();
ROLLBACK;
