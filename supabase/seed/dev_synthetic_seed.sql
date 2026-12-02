-- SYNTHETIC DEVELOPMENT FIXTURE — NOT OFFICIAL KMC DATA
-- Never present these coordinates, ward boundaries, or categories as verified KMC municipal records.
-- Only execute in isolated local development / CI test databases.

SET search_path = public, extensions, pg_temp;

INSERT INTO public.waste_categories (code, name_en, name_te, description_en, default_priority, requires_photo, sort_order)
VALUES
  ('HOUSEHOLD_OVERFLOW', 'Household Waste Overflow', 'గృహ వ్యర్థాల ఓవర్‌ఫ్లో', 'Overflowing domestic waste bins or roadside garbage piles', 'medium', true, 1),
  ('OPEN_DUMPING', 'Illegal Open Dumping', 'బహిరంగ వ్యర్థాల వేయడం', 'Unauthorized open-plot or roadside waste dumping', 'high', true, 2),
  ('DRAINAGE_BLOCK', 'Drainage Silt & Waste Blockage', 'కాలువ వ్యర్థాల అడ్డుకట్ట', 'Solid waste obstructing stormwater or roadside drains', 'high', true, 3),
  ('CONSTRUCTION_DEBRIS', 'Construction & Demolition Debris', 'నిర్మాణ వ్యర్థాలు', 'Uncollected rubble, concrete, or demolition material', 'low', true, 4),
  ('BIOMEDICAL_HAZARD', 'Suspected Biomedical / Hazardous Waste', 'ప్రమాదకర / వైద్య వ్యర్థాలు', 'Potentially hazardous waste requiring urgent handling', 'critical', true, 5),
  ('DEAD_ANIMAL', 'Dead Animal Removal', 'మృత జంతువు తొలగింపు', 'Public hygiene carcass removal request', 'critical', false, 6)
ON CONFLICT (code) DO NOTHING;

INSERT INTO public.service_targets (
  category_id, priority, triage_sla_minutes, assignment_sla_minutes,
  resolution_sla_minutes, verification_sla_minutes, reopen_window_days, escalation_after_minutes
)
SELECT NULL, p::public.report_priority,
  CASE p WHEN 'critical' THEN 30 WHEN 'high' THEN 120 WHEN 'medium' THEN 240 ELSE 480 END,
  CASE p WHEN 'critical' THEN 60 WHEN 'high' THEN 240 WHEN 'medium' THEN 480 ELSE 960 END,
  CASE p WHEN 'critical' THEN 240 WHEN 'high' THEN 720 WHEN 'medium' THEN 1440 ELSE 2880 END,
  CASE p WHEN 'critical' THEN 60 WHEN 'high' THEN 240 WHEN 'medium' THEN 480 ELSE 720 END,
  7,
  CASE p WHEN 'critical' THEN 120 WHEN 'high' THEN 360 WHEN 'medium' THEN 720 ELSE 1440 END
FROM unnest(ARRAY['critical', 'high', 'medium', 'low']) AS p
WHERE NOT EXISTS (SELECT 1 FROM public.service_targets st WHERE st.category_id IS NULL AND st.priority = p::public.report_priority);

-- Synthetic unconfirmed bounding boxes purely for local spatial testing (NOT official KMC ward boundaries)
INSERT INTO public.wards (
  ward_code, ward_name_en, ward_name_te, zone_name,
  boundary_geom, centroid_geom, geography_source, boundary_status, is_authoritative
)
VALUES
  (
    'SYNTH_DEV_W01',
    'Synthetic Dev Ward 01 (Unconfirmed)',
    'సింథటిక్ డెవ్ వార్డ్ 01',
    'SYNTHETIC_ZONE_A',
    ST_Multi(ST_GeomFromText('POLYGON((82.2200 16.9600, 82.2400 16.9600, 82.2400 16.9800, 82.2200 16.9800, 82.2200 16.9600))', 4326)),
    ST_GeomFromText('POINT(82.2300 16.9700)', 4326),
    'synthetic_dev_fixture_not_official_kmc',
    'unconfirmed',
    false
  ),
  (
    'SYNTH_DEV_W02',
    'Synthetic Dev Ward 02 (Unconfirmed)',
    'సింథటిక్ డెవ్ వార్డ్ 02',
    'SYNTHETIC_ZONE_B',
    ST_Multi(ST_GeomFromText('POLYGON((82.2400 16.9600, 82.2600 16.9600, 82.2600 16.9800, 82.2400 16.9800, 82.2400 16.9600))', 4326)),
    ST_GeomFromText('POINT(82.2500 16.9700)', 4326),
    'synthetic_dev_fixture_not_official_kmc',
    'unconfirmed',
    false
  )
ON CONFLICT (ward_code) DO NOTHING;
