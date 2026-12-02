-- Migration 0014: Seed Canonical Reference Waste Categories & Default SLA Targets
-- Root-cause fix: waste_categories & default service_targets are reference operational data
-- required in staging/production (previously only present in dev_synthetic_seed.sql),
-- which left Citizen App's Waste Category selector empty (`200 []`) on fresh databases.
-- Does NOT insert any synthetic ward boundaries or fake geospatial coordinates.

SET search_path = public, extensions, pg_temp;

INSERT INTO public.waste_categories (
  code, name_en, name_te, description_en, default_priority, requires_photo, is_active, sort_order
)
VALUES
  ('HOUSEHOLD_OVERFLOW', 'Household Waste Overflow', 'గృహ వ్యర్థాల ఓవర్‌ఫ్లో', 'Overflowing domestic waste bins or roadside garbage piles', 'medium', true, true, 1),
  ('OPEN_DUMPING', 'Illegal Open Dumping', 'బహిరంగ వ్యర్థాల వేయడం', 'Unauthorized open-plot or roadside waste dumping', 'high', true, true, 2),
  ('DRAINAGE_BLOCK', 'Drainage Silt & Waste Blockage', 'కాలువ వ్యర్థాల అడ్డుకట్ట', 'Solid waste obstructing stormwater or roadside drains', 'high', true, true, 3),
  ('CONSTRUCTION_DEBRIS', 'Construction & Demolition Debris', 'నిర్మాణ వ్యర్థాలు', 'Uncollected rubble, concrete, or demolition material', 'low', true, true, 4),
  ('BIOMEDICAL_HAZARD', 'Suspected Biomedical / Hazardous Waste', 'ప్రమాదకర / వైద్య వ్యర్థాలు', 'Potentially hazardous waste requiring urgent handling', 'critical', true, true, 5),
  ('DEAD_ANIMAL', 'Dead Animal Removal', 'మృత జంతువు తొలగింపు', 'Public hygiene carcass removal request', 'critical', false, true, 6)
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
WHERE NOT EXISTS (
  SELECT 1
  FROM public.service_targets st
  WHERE st.category_id IS NULL
    AND st.priority = p::public.report_priority
);
