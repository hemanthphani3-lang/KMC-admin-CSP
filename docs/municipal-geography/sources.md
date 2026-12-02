# Authoritative & Supporting Sources Registry

## 1. Source Priority & Provenance Rules

Sources are researched in strict hierarchy:
1. Andhra Pradesh Gazette notifications
2. Kakinada Municipal Corporation (KMC) official publications
3. AP CDMA municipal portals and GIS resources
4. Andhra Pradesh State Election Commission (APSEC) publications
5. Official government survey / census / administrative boundary datasets
6. Supporting context references (such as OpenStreetMap urban nodes) for extent sanity checks only

No unverified third-party source or historical pre-2026 50-ward dataset is used to fabricate 66-ward boundaries.

## 2. Official Documents Archived Locally (`docs/municipal-geography/sources/`)

| File | Publishing Authority | Document / Date | Size (Bytes) | Original URL | What It Establishes | Limitations |
| :--- | :--- | :--- | ---: | :--- | :--- | :--- |
| `APSEC_Vital_Statistics_Phase_II_23_ULBs_2026.pdf` | AP State Election Commission | Phase-II ULBs Vital Statistics (2026) | 185,466 | `https://sec.ap.gov.in/Uploads/Doc26/Vital%20Statistics%20-%20Phase%20II%20Elections%20-%2023%20ULBs.pdf` | Confirms **Kakinada Municipal Corporation** (`District: Kakinada`) consists of **66 Wards**, direct Mayor election (`BC (Women)`). | No cardinal street-by-street boundary descriptions or GIS polygons. |
| `APSEC_4_MCs_Notifications_2026.pdf` | AP State Election Commission | Notification `1490/SEC-F1/2026-1` & `-2` (`12.11.2026`) | 1,121,568 | `https://sec.ap.gov.in/Uploads/Doc26/4%20MCs%20Notifications.pdf` | Legal election notification grouping Kakinada in Phase-II with Srikakulam (`60`), Rajamahendravaram (`72`), Mangalagiri-Tadepalli (`62`). | Does not contain ward delimitation schedule or GIS geometry. |
| `APSEC_MAYOR_Reservation_2026.pdf` | APSEC / MA&UD Dept. | `G.O.Ms.No. 252` (`12.10.2026`) | 1,106,737 | `https://sec.ap.gov.in/Uploads/Doc26/Res/MAYOR.pdf` | Statutory Mayor reservation (`BC (Women)`) for Kakinada Municipal Corporation. | Scanned reservation GO; contains no ward delimitation map. |
| `APSEC_Election_Schedule_2026.pdf` | AP State Election Commission | 2026 Election Schedule | 112,368 | `https://sec.ap.gov.in/` (Doc26) | 2026 municipal election milestone schedule. | Contains schedule dates only, no spatial ward definitions. |

## 3. Online Portals & Statutory Cross-Checks Recorded

| Portal / Document | Outcome Observed | Facts Verified | Blocking Barrier / Limitation |
| :--- | :--- | :--- | :--- |
| **AP e-Gazette (`apegazette.ap.gov.in`)** | `ConnectionError` / timeout | Referenced target notification dated **21 October 2026**. | Direct automated HTTP access refused/timed out. |
| **AP e-Gazette CGG (`apegazette.cgg.gov.in`)** | HTTP `200` with WAF block (`Request Rejected`) | Gateway active behind government WAF. | Cannot programmatically extract the 21 Oct 2026 Gazette PDF without browser/local municipal upload. |
| **APSEC Ward Reservation PDFs (`/Uploads/Doc26/Res/MC_Kakinada.pdf`, `Phase2/MC_Kakinada.pdf`, `PhaseII/MC_Kakinada.pdf`)** | HTTP `404` | Not hosted at guessed reservation paths. | Unavailable at enumerated URLs. |
| **MA&UD `G.O.Ms.No. 65` (`24.03.2026`)** | Verified via legal citations | Amends 2005 Rules setting `3,00,000–4,00,000` population slab = **66 elected members**. | Framework rule only; not the ward boundary schedule. |
| **CDMA Open ULB Registry (`https://apcmms.ap.gov.in/apiv1/open/ulbs`) & GIS (`https://kakinada.cdma.ap.gov.in/`)** | HTTP `200` API JSON + Sachivalayam UI | `ulb_id = 69`, `erp_ulb_id = 1060`, centroid `(16.98904, 82.24747)`. `ulb_gos` returned `0` entries. | CDMA GIS exposes Sachivalayam lookup rather than open 66-ward election polygons. |
| **DataMeet `Municipal_Spatial_Data` & OSM Nominatim / Overpass** | Checked / Overpass timed out | OSM confirms city urban nodes inside `[16.88..17.08, 82.15..82.35]` and flags rural homonymous villages outside city limits. | No open 66-ward boundary polygons exist; Overpass cannot substitute for official KMC boundaries. |

All verified online source metadata is seeded into PostgreSQL table `public.geography_sources` via `supabase/migrations/202612020016_seed_kakinada_66_ward_register.sql`.
