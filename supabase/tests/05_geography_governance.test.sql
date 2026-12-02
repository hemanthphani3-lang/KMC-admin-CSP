-- pgTAP Suite 05: Municipal Geography Governance, Validation, Approval & Rollback Constraints
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap;
SELECT plan(9);

INSERT INTO auth.users (id, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, aud, role)
VALUES
  ('aaaaaaaa-0000-4000-8000-000000000001', 'comm_geo@test.local', now(), '{"provisioning_mode":"staff_invite"}'::jsonb, '{"full_name":"Geo Commissioner"}'::jsonb, 'authenticated', 'authenticated'),
  ('aaaaaaaa-0000-4000-8000-000000000002', 'officer_geo@test.local', now(), '{"provisioning_mode":"staff_invite"}'::jsonb, '{"full_name":"Geo Officer"}'::jsonb, 'authenticated', 'authenticated'),
  ('aaaaaaaa-0000-4000-8000-000000000003', 'cit_geo@test.local', now(), '{}'::jsonb, '{"full_name":"Geo Citizen"}'::jsonb, 'authenticated', 'authenticated')
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.user_roles (user_id, role)
VALUES
  ('aaaaaaaa-0000-4000-8000-000000000001', 'commissioner'),
  ('aaaaaaaa-0000-4000-8000-000000000002', 'sanitation_officer'),
  ('aaaaaaaa-0000-4000-8000-000000000003', 'citizen')
ON CONFLICT DO NOTHING;

-- 1. Verify all 66 KMC ward slots exist & none have authoritative fake boundaries
SELECT is(
  (SELECT count(*)::int FROM public.wards WHERE ward_code LIKE 'KMC_W%' AND ward_number BETWEEN 1 AND 66),
  66,
  'All 66 continuous KMC ward register slots exist'
);

SELECT is(
  (SELECT count(*)::int FROM public.wards WHERE ward_code LIKE 'KMC_W%' AND (is_authoritative = true OR boundary_geom IS NOT NULL)),
  0,
  'Zero KMC ward slots contain invented polygons or false authoritative flags by default'
);

-- 2. Citizen cannot submit candidate boundary
SELECT set_config('request.jwt.claims', '{"sub":"aaaaaaaa-0000-4000-8000-000000000003","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT throws_ok(
  $$
    SELECT public.submit_candidate_ward_boundary(
      (SELECT id FROM public.wards WHERE ward_code = 'KMC_W01'),
      '{"type":"Polygon","coordinates":[[[82.22,16.97],[82.23,16.97],[82.23,16.98],[82.22,16.98],[82.22,16.97]]]}'::jsonb
    )
  $$,
  '42501',
  NULL,
  'Citizen JWT is rejected from submitting ward boundary candidates'
);

-- 3. Officer can submit valid draft candidate (stays non-authoritative) & invalid out-of-extent fails
SELECT set_config('request.jwt.claims', '{"sub":"aaaaaaaa-0000-4000-8000-000000000002","role":"authenticated"}', true);

SELECT throws_ok(
  $$
    SELECT public.submit_candidate_ward_boundary(
      (SELECT id FROM public.wards WHERE ward_code = 'KMC_W01'),
      '{"type":"Polygon","coordinates":[[[77.00,12.00],[77.02,12.00],[77.02,12.02],[77.00,12.02],[77.00,12.00]]]}'::jsonb
    )
  $$,
  '22023',
  NULL,
  'Out-of-Kakinada extent polygon is rejected'
);

SELECT is(
  (SELECT (public.submit_candidate_ward_boundary(
    (SELECT id FROM public.wards WHERE ward_code = 'KMC_W01'),
    '{"type":"Polygon","coordinates":[[[82.225,16.975],[82.235,16.975],[82.235,16.985],[82.225,16.985],[82.225,16.975]]]}'::jsonb,
    'manual_digitization',
    'Test Gazette Schedule',
    NULL,
    DATE '2026-10-21',
    'test_digitize',
    12.5,
    'medium',
    'Draft boundary v1',
    NULL,
    true
  ))->>'verification_status'),
  'needs_review',
  'Officer candidate submission enters needs_review without self-approval'
);

-- 4. Report inside draft/needs_review polygon keeps geography_confirmed = false
SELECT is(
  (SELECT geography_confirmed FROM public.lookup_ward_for_point(16.980, 82.230)),
  false,
  'Draft / needs_review boundary must not confirm ward geography'
);

-- 5. Officer cannot municipally approve official boundary
SELECT throws_ok(
  $$
    SELECT public.review_ward_boundary_version(
      (SELECT id FROM public.ward_boundary_versions WHERE ward_id = (SELECT id FROM public.wards WHERE ward_code = 'KMC_W01') ORDER BY version_number DESC LIMIT 1),
      'approved_official',
      'Unauthorized self approval attempt'
    )
  $$,
  '42501',
  NULL,
  'Sanitation Officer cannot municipally approve official boundaries'
);

-- 6. Commissioner can verify & municipally approve -> lookup_ward_for_point returns geography_confirmed = true
SELECT set_config('request.jwt.claims', '{"sub":"aaaaaaaa-0000-4000-8000-000000000001","role":"authenticated"}', true);

SELECT is(
  (SELECT (public.review_ward_boundary_version(
    (SELECT id FROM public.ward_boundary_versions WHERE ward_id = (SELECT id FROM public.wards WHERE ward_code = 'KMC_W01') ORDER BY version_number DESC LIMIT 1),
    'approved_official',
    'Verified against Gazette PDF'
  ))->>'is_authoritative')::boolean,
  true,
  'Commissioner municipal approval promotes version to authoritative'
);

SELECT is(
  (SELECT geography_confirmed FROM public.lookup_ward_for_point(16.980, 82.230)),
  true,
  'Municipally approved authoritative boundary sets geography_confirmed = true'
);

SELECT * FROM finish();
ROLLBACK;
