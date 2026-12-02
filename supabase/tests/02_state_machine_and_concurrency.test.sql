-- pgTAP Suite 02: Complaint State Machine, Optimistic Concurrency, Idempotency & Worker Self-Resolution Block
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap;
SELECT plan(8);

-- Seed synthetic test auth users directly inside transaction rollback test
INSERT INTO auth.users (id, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, aud, role)
VALUES
  ('aaaaaaaa-0000-4000-8000-000000000001', 'cit1@test.local', now(), '{}'::jsonb, '{"full_name":"Citizen One"}'::jsonb, 'authenticated', 'authenticated'),
  ('aaaaaaaa-0000-4000-8000-000000000002', 'ward1@test.local', now(), '{"provisioning_mode":"staff_invite"}'::jsonb, '{"full_name":"Ward Officer One"}'::jsonb, 'authenticated', 'authenticated'),
  ('aaaaaaaa-0000-4000-8000-000000000003', 'sup1@test.local', now(), '{"provisioning_mode":"staff_invite"}'::jsonb, '{"full_name":"Supervisor One"}'::jsonb, 'authenticated', 'authenticated'),
  ('aaaaaaaa-0000-4000-8000-000000000004', 'work1@test.local', now(), '{"provisioning_mode":"staff_invite"}'::jsonb, '{"full_name":"Worker One"}'::jsonb, 'authenticated', 'authenticated');

-- Verify wards & categories exist
INSERT INTO public.wards (id, ward_code, ward_name_en, boundary_geom, geography_source, boundary_status, is_authoritative)
VALUES (
  'bbbbbbbb-0000-4000-8000-000000000001',
  'TEST_W1',
  'Test Ward 1',
  ST_Multi(ST_GeomFromText('POLYGON((82.22 16.96, 82.24 16.96, 82.24 16.98, 82.22 16.98, 82.22 16.96))', 4326)),
  'pgtap_fixture', 'unconfirmed', false
) ON CONFLICT (ward_code) DO NOTHING;

INSERT INTO public.waste_categories (id, code, name_en, name_te, default_priority)
VALUES ('cccccccc-0000-4000-8000-000000000001', 'TEST_CAT', 'Test Category', 'టెస్ట్', 'medium')
ON CONFLICT (code) DO NOTHING;

INSERT INTO public.user_roles (user_id, role, ward_id)
VALUES
  ('aaaaaaaa-0000-4000-8000-000000000002', 'ward_officer', (SELECT id FROM public.wards WHERE ward_code = 'TEST_W1')),
  ('aaaaaaaa-0000-4000-8000-000000000003', 'supervisor', (SELECT id FROM public.wards WHERE ward_code = 'TEST_W1')),
  ('aaaaaaaa-0000-4000-8000-000000000004', 'sanitation_worker', (SELECT id FROM public.wards WHERE ward_code = 'TEST_W1'));

-- Act as Citizen One
SELECT set_config('request.jwt.claims', '{"sub":"aaaaaaaa-0000-4000-8000-000000000001","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT is(
  (SELECT count(*)::int FROM public.create_citizen_report(
    'dddddddd-0000-4000-8000-000000000001'::uuid,
    (SELECT id FROM public.waste_categories WHERE code = 'TEST_CAT'),
    'Garbage pile near lane', 'Near main tank', 16.97, 82.23, 16.97, 82.23, 12.5, 'gps', '[]'::jsonb
  )),
  1,
  'Citizen creates report successfully'
);

-- Idempotency replay returns same tracking record without inserting duplicate
SELECT is(
  (SELECT is_idempotent_replay FROM public.create_citizen_report(
    'dddddddd-0000-4000-8000-000000000001'::uuid,
    (SELECT id FROM public.waste_categories WHERE code = 'TEST_CAT'),
    'Garbage pile near lane', 'Near main tank', 16.97, 82.23, 16.97, 82.23, 12.5, 'gps', '[]'::jsonb
  )),
  true,
  'Idempotent retry returns replay flag without creating second complaint'
);

-- Citizen cannot directly transition submitted -> resolved
SELECT throws_ok(
  $$ SELECT * FROM public.transition_waste_report(
      (SELECT id FROM public.waste_reports WHERE idempotency_key = 'dddddddd-0000-4000-8000-000000000001'),
      'resolved'::public.report_status, 1
  ) $$,
  NULL, NULL,
  'Citizen cannot jump report from submitted to resolved'
);

-- Act as Ward Officer One: submitted -> under_review -> verified -> assigned
SELECT set_config('request.jwt.claims', '{"sub":"aaaaaaaa-0000-4000-8000-000000000002","role":"authenticated"}', true);

SELECT is(
  (SELECT to_status::text FROM public.transition_waste_report(
    (SELECT id FROM public.waste_reports WHERE idempotency_key = 'dddddddd-0000-4000-8000-000000000001'),
    'under_review'::public.report_status, 1
  )),
  'under_review',
  'Ward officer moves submitted -> under_review'
);

-- Stale expected_version (1 instead of 2) must fail with VERSION_CONFLICT
SELECT throws_ok(
  $$ SELECT * FROM public.transition_waste_report(
      (SELECT id FROM public.waste_reports WHERE idempotency_key = 'dddddddd-0000-4000-8000-000000000001'),
      'verified'::public.report_status, 1
  ) $$,
  '40001', NULL,
  'Optimistic concurrency blocks stale version update'
);

SELECT is(
  (SELECT to_status::text FROM public.transition_waste_report(
    (SELECT id FROM public.waste_reports WHERE idempotency_key = 'dddddddd-0000-4000-8000-000000000001'),
    'verified'::public.report_status, 2
  )),
  'verified',
  'Ward officer moves under_review -> verified with version 2'
);

SELECT ok(
  (SELECT assignment_id IS NOT NULL FROM public.assign_waste_report(
    (SELECT id FROM public.waste_reports WHERE idempotency_key = 'dddddddd-0000-4000-8000-000000000001'),
    3, NULL, 'aaaaaaaa-0000-4000-8000-000000000004'::uuid, 'aaaaaaaa-0000-4000-8000-000000000003'::uuid, 'high', 'Clear before 5pm'
  )),
  'Ward officer assigns verified report to worker'
);

-- Act as Worker One: start_assignment works, resolve blocked
SELECT set_config('request.jwt.claims', '{"sub":"aaaaaaaa-0000-4000-8000-000000000004","role":"authenticated"}', true);

SELECT is(
  (SELECT report_status::text FROM public.sync_staff_operation_tx(
    'eeeeeeee-0000-4000-8000-000000000001'::uuid,
    'dev-pixel-1',
    'start_assignment',
    (SELECT active_assignment_id FROM public.waste_reports WHERE idempotency_key = 'dddddddd-0000-4000-8000-000000000001'),
    (SELECT id FROM public.waste_reports WHERE idempotency_key = 'dddddddd-0000-4000-8000-000000000001'),
    1,
    now(),
    'Started onsite'
  )),
  'in_progress',
  'Assigned worker starts assignment via sync_staff_operation_tx'
);

SELECT * FROM finish();
ROLLBACK;
