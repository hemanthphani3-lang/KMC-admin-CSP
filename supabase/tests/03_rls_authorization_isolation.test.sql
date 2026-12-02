-- pgTAP Suite 03: Row Level Security (RLS) Cross-Citizen, Cross-Ward, Suspension & Privilege Escalation Tests
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap;
SELECT plan(8);

INSERT INTO auth.users (id, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, aud, role)
VALUES
  ('11111111-0000-4000-8000-000000000001', 'citA@test.local', now(), '{}'::jsonb, '{"full_name":"Citizen A"}'::jsonb, 'authenticated', 'authenticated'),
  ('11111111-0000-4000-8000-000000000002', 'citB@test.local', now(), '{}'::jsonb, '{"full_name":"Citizen B"}'::jsonb, 'authenticated', 'authenticated'),
  ('11111111-0000-4000-8000-000000000003', 'wardA@test.local', now(), '{"provisioning_mode":"staff_invite"}'::jsonb, '{"full_name":"Ward Officer A"}'::jsonb, 'authenticated', 'authenticated'),
  ('11111111-0000-4000-8000-000000000004', 'wardB@test.local', now(), '{"provisioning_mode":"staff_invite"}'::jsonb, '{"full_name":"Ward Officer B"}'::jsonb, 'authenticated', 'authenticated');

INSERT INTO public.wards (id, ward_code, ward_name_en, boundary_geom, geography_source, boundary_status, is_authoritative)
VALUES
  ('22222222-0000-4000-8000-000000000001', 'RLS_W1', 'RLS Ward 1', ST_Multi(ST_GeomFromText('POLYGON((82.22 16.96, 82.23 16.96, 82.23 16.97, 82.22 16.97, 82.22 16.96))', 4326)), 'pgtap', 'unconfirmed', false),
  ('22222222-0000-4000-8000-000000000002', 'RLS_W2', 'RLS Ward 2', ST_Multi(ST_GeomFromText('POLYGON((82.24 16.96, 82.25 16.96, 82.25 16.97, 82.24 16.97, 82.24 16.96))', 4326)), 'pgtap', 'unconfirmed', false)
ON CONFLICT (ward_code) DO NOTHING;

INSERT INTO public.waste_categories (id, code, name_en, name_te)
VALUES ('33333333-0000-4000-8000-000000000001', 'RLS_CAT', 'RLS Cat', 'కేట్')
ON CONFLICT (code) DO NOTHING;

INSERT INTO public.user_roles (user_id, role, ward_id)
VALUES
  ('11111111-0000-4000-8000-000000000003', 'ward_officer', (SELECT id FROM public.wards WHERE ward_code = 'RLS_W1')),
  ('11111111-0000-4000-8000-000000000004', 'ward_officer', (SELECT id FROM public.wards WHERE ward_code = 'RLS_W2'));

-- Citizen A creates report in RLS_W1
SELECT set_config('request.jwt.claims', '{"sub":"11111111-0000-4000-8000-000000000001","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT ok(
  (SELECT report_id IS NOT NULL FROM public.create_citizen_report(
    '44444444-0000-4000-8000-000000000001'::uuid,
    (SELECT id FROM public.waste_categories WHERE code = 'RLS_CAT'),
    'Report in Ward 1', NULL, 16.965, 82.225, 16.965, 82.225, 10.0, 'gps', '[]'::jsonb
  )),
  'Citizen A creates report in Ward 1'
);

-- Citizen A cannot escalate own role in user_roles
SELECT throws_ok(
  $$ INSERT INTO public.user_roles (user_id, role) VALUES ('11111111-0000-4000-8000-000000000001', 'super_admin') $$,
  '42501', NULL,
  'Citizen cannot insert super_admin into user_roles'
);

-- Citizen B cannot read Citizen A report
SELECT set_config('request.jwt.claims', '{"sub":"11111111-0000-4000-8000-000000000002","role":"authenticated"}', true);
SELECT is(
  (SELECT count(*)::int FROM public.waste_reports WHERE idempotency_key = '44444444-0000-4000-8000-000000000001'),
  0,
  'Citizen B sees 0 rows of Citizen A private reports'
);

-- Ward Officer B (RLS_W2) cannot read Ward 1 report
SELECT set_config('request.jwt.claims', '{"sub":"11111111-0000-4000-8000-000000000004","role":"authenticated"}', true);
SELECT is(
  (SELECT count(*)::int FROM public.waste_reports WHERE idempotency_key = '44444444-0000-4000-8000-000000000001'),
  0,
  'Ward Officer B cannot see Ward 1 reports'
);

-- Ward Officer B cannot transition Ward 1 report
SELECT throws_ok(
  $$ SELECT * FROM public.transition_waste_report(
      (SELECT id FROM public.waste_reports WHERE idempotency_key = '44444444-0000-4000-8000-000000000001'),
      'under_review'::public.report_status, 1
  ) $$,
  NULL, NULL,
  'Ward Officer B cannot transition Ward 1 report'
);

-- Ward Officer A CAN see Ward 1 report
SELECT set_config('request.jwt.claims', '{"sub":"11111111-0000-4000-8000-000000000003","role":"authenticated"}', true);
SELECT is(
  (SELECT count(*)::int FROM public.waste_reports WHERE idempotency_key = '44444444-0000-4000-8000-000000000001'),
  1,
  'Ward Officer A sees Ward 1 report'
);

-- Suspend Citizen A (switch back to postgres briefly to suspend, then test active JWT check)
RESET ROLE;
UPDATE public.profiles SET account_status = 'suspended' WHERE id = '11111111-0000-4000-8000-000000000001';

SELECT set_config('request.jwt.claims', '{"sub":"11111111-0000-4000-8000-000000000001","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT is(
  (SELECT count(*)::int FROM public.waste_reports WHERE idempotency_key = '44444444-0000-4000-8000-000000000001'),
  0,
  'Suspended Citizen A immediately loses RLS access despite valid JWT'
);

SELECT throws_ok(
  $$ SELECT * FROM public.create_citizen_report(
    '44444444-0000-4000-8000-000000000099'::uuid,
    (SELECT id FROM public.waste_categories WHERE code = 'RLS_CAT'),
    'Suspended attempt', NULL, 16.965, 82.225, 16.965, 82.225, 10.0, 'gps', '[]'::jsonb
  ) $$,
  '42501', NULL,
  'Suspended citizen cannot create reports'
);

SELECT * FROM finish();
ROLLBACK;
