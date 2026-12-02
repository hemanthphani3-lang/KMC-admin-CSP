-- Migration 0016: Register Verified 2026 Research Sources & 66 KMC Ward Slots
-- Records exact verified statutory/election sources in geography_sources and creates
-- KMC_W01..KMC_W66 ward register slots in `wards` with NULL boundary_geom,
-- verification_status = 'researching', and is_authoritative = false.
-- Does NOT fabricate ward names, cardinals, localities, or polygon geometries.

SET search_path = public, extensions, pg_temp;

WITH src_rows AS (
  INSERT INTO public.geography_sources (
    id, source_name, publishing_authority, source_type, source_url,
    publication_date, downloaded_at, document_version, is_official, limitations, notes
  )
  VALUES
    (
      '11111111-1111-4111-8111-000000000001'::uuid,
      'G.O.Ms.No. 65 — AP Municipal Corporations (Fixation of Strength of Elected Members) Amendment Rules, 2026',
      'Municipal Administration & Urban Development (MA&UD) Dept., Govt. of Andhra Pradesh',
      'gazette_notification',
      'https://apegazette.cgg.gov.in/',
      DATE '2026-03-24',
      TIMESTAMPTZ '2026-12-02T03:00:00Z',
      'G.O.Ms.No. 65 (24.03.2026)',
      true,
      'Establishes population bracket 3,00,000–4,00,000 -> 66 elected members; does not contain ward-by-ward street boundary schedules.',
      'Cross-verified via High Court writ references and MA&UD delimitation directives.'
    ),
    (
      '11111111-1111-4111-8111-000000000002'::uuid,
      'APSEC Phase-II ULB Vital Statistics & Notification 1490/SEC-F1/2026-1 (Kakinada Municipal Corporation — 66 Wards)',
      'Andhra Pradesh State Election Commission (APSEC)',
      'apsec_notification',
      'https://sec.ap.gov.in/Uploads/Doc26/Vital%20Statistics%20-%20Phase%20II%20Elections%20-%2023%20ULBs.pdf',
      DATE '2026-11-12',
      TIMESTAMPTZ '2026-12-02T03:22:00Z',
      'Notification 1490/SEC-F1/2026 (Phase II)',
      true,
      'Establishes 66 wards for Kakinada Municipal Corporation and Mayor reservation (BC Women); does not include GIS polygon files or street-level boundary schedule.',
      'Original official PDFs archived under docs/municipal-geography/sources/.'
    ),
    (
      '11111111-1111-4111-8111-000000000003'::uuid,
      'CDMA Kakinada ULB Profile Registry (ulb_id = 69)',
      'Commissioner & Director of Municipal Administration (CDMA), Govt. of Andhra Pradesh',
      'cdma_portal',
      'https://apcmms.ap.gov.in/apiv1/open/ulbs',
      NULL,
      TIMESTAMPTZ '2026-12-02T03:18:00Z',
      'ulb_id=69 / erp_ulb_id=1060',
      true,
      'Establishes official KMC centroid (16.98904, 82.24747) and domain mapping; public ULB GO feed returned 0 entries and GIS map exposes Sachivalayam view rather than 66-ward election polygons.',
      'Reference anchor for extent sanity bounds only.'
    )
  ON CONFLICT (id) DO NOTHING
  RETURNING id
)
INSERT INTO public.wards (
  ward_code,
  ward_number,
  ward_name_en,
  official_name,
  description,
  delimitation_version,
  source_id,
  geography_source,
  boundary_status,
  verification_status,
  is_authoritative,
  is_active
)
SELECT
  'KMC_W' || lpad(gs::text, 2, '0') AS ward_code,
  gs AS ward_number,
  'Kakinada Ward ' || lpad(gs::text, 2, '0') AS ward_name_en,
  NULL AS official_name,
  'Electoral ward ' || gs || ' of 66 verified via APSEC Phase-II Vital Statistics (12.11.2026). Official cardinal boundaries from the 21 October 2026 Gazette remain unretrieved (unknown).' AS description,
  '2026_66_ward_delimitation' AS delimitation_version,
  '11111111-1111-4111-8111-000000000002'::uuid AS source_id,
  'apsec_phase2_2026_gazette_pending' AS geography_source,
  'unconfirmed'::public.boundary_status_type AS boundary_status,
  'researching'::public.boundary_verification_status AS verification_status,
  false AS is_authoritative,
  true AS is_active
FROM generate_series(1, 66) AS gs
ON CONFLICT (ward_code) DO NOTHING;
