# System Architecture — KMC Clean City

## 1. High-Level Architectural Topology

KMC Clean City uses a **single-backend, multi-client modular architecture** anchored on Supabase (PostgreSQL + PostGIS + Auth + Storage + Edge Functions + Realtime). Three separate client applications connect over HTTPS/WSS using only the Supabase **publishable/anon** key and user-scoped JWTs. Privileged operations execute solely within trusted PostgreSQL functions or Supabase Edge Functions holding server-only credentials.

```mermaid
flowchart TB
    subgraph Clients["Client Applications (Untrusted Edge)"]
        Admin["KMC Admin Website\n(React + TS + MapLibre)"]
        Citizen["Citizen Mobile App\n(Flutter + Drift SQLite)"]
        Staff["Sanitation Staff App\n(Flutter + Drift SQLite)"]
    end

    subgraph Supabase["Supabase Platform (Authoritative Backend)"]
        Auth["Supabase Auth\n(JWT, Email Verification, MFA, Revocation)"]
        PostgREST["PostgREST API\n(RLS-Enforced Reads & RPCs)"]
        Edge["Supabase Edge Functions\n(Deno/TS Trusted Business Logic)"]
        Realtime["Supabase Realtime\n(Selective In-App UI Live Updates)"]
        Storage["Supabase Storage\n(Private Media Buckets + Signed URLs)"]
        DB[("PostgreSQL 16 + PostGIS\n(Source of Truth + Outbox + pg_cron)")]
    end

    subgraph Delivery["External Notification Transports (Server-Only)"]
        Email["Transactional Email (SMTP/API)"]
        APNs["Apple Push Notification Service (APNs)"]
        UnifiedPush["Non-Firebase Android Push\n(UnifiedPush / Self-Hosted ntfy Distributor)"]
    end

    subgraph OptionalAI["Optional Decoupled Service (Phase 7)"]
        FastAPI["Intelligence API\n(Python + FastAPI + Docker)"]
    end

    Admin -->|HTTPS + User JWT| Auth
    Admin -->|HTTPS + RLS| PostgREST
    Admin -->|HTTPS + JWT| Edge
    Admin -->|WSS Selective| Realtime

    Citizen -->|HTTPS + User JWT| Auth
    Citizen -->|HTTPS + RLS| PostgREST
    Citizen -->|HTTPS + JWT| Edge
    Citizen -->|Signed URL PUT/GET| Storage

    Staff -->|HTTPS + User JWT| Auth
    Staff -->|HTTPS + RLS| PostgREST
    Staff -->|HTTPS + JWT| Edge
    Staff -->|Signed URL PUT/GET| Storage
    Staff -->|WSS Selective| Realtime

    Edge --> DB
    Edge --> Storage
    PostgREST --> DB
    Auth --> DB
    Realtime --> DB

    Edge --> Email
    Edge --> APNs
    Edge --> UnifiedPush

    Edge -.->|"Async Optional Advisory Only\n(Circuit Breaker + Timeout)"| FastAPI
    FastAPI -.->|"Read-Only / Advisory Writeback via Service Contract"| DB
```

## 2. Core Architectural Decisions

| Decision | Choice | Rationale & Trade-offs |
| :--- | :--- | :--- |
| **Backend Consolidation** | Supabase (PostgreSQL, PostGIS, Auth, Storage, Edge Functions, Realtime) | Eliminates distributed service sprawl (no Kafka, no Kubernetes, no microservice mesh) while preserving transactional integrity between domain mutations, audit logs, and notification outbox events. |
| **Zero Firebase Policy** | Strictly prohibited across all apps and infra | Complies with Section 2 non-negotiables. Authentication uses Supabase Auth; offline sync uses Drift/SQLite; iOS push uses APNs; Android push uses UnifiedPush (open standard, no Google/Firebase dependency). |
| **Authorization Enforcement** | PostgreSQL RLS + `SECURITY DEFINER` state-transition functions + Edge Function checks | Client apps never govern access. Even if an attacker extracts the publishable key and calls PostgREST directly, RLS restricts rows and blocks unauthorized updates/deletes. |
| **State Transitions** | Controlled PostgreSQL transactional RPCs invoked via Edge Functions / direct authenticated RPC | Guarantees atomic state updates, optimistic concurrency (`version` check), actor role/scope verification, `report_status_history` insertion, `audit_logs` insertion, and `notification_outbox` enqueueing in one ACID transaction. |
| **Media Security** | Private Supabase Storage buckets (`report-media-private`, `task-evidence-private`) | Public URLs are disabled. Uploads and views require short-lived signed URLs issued only after validating user authorization, file MIME type, size bounds, and object ownership. |
| **Notification Reliability** | Transactional PostgreSQL Outbox (`notification_outbox` + `notification_deliveries`) | Prevents lost notifications or phantom notifications on rollback. Edge Function workers read outbox items using `FOR UPDATE SKIP LOCKED` and enforce per-event/per-channel idempotency keys. |
| **Non-Firebase Android Push** | **UnifiedPush** (VAPID/WebPush payload encryption to distributor endpoint) + in-app Realtime/polling fallback | Evaluated alternatives: (1) *FCM*: prohibited; (2) *Custom persistent background socket*: killed by Android Doze/OEM battery savers and drains low-end devices; (3) *OEM Push (HMS/Mi)*: fragmented; (4) *UnifiedPush (e.g., ntfy distributor)*: open standard, zero Google/Firebase SDKs, supports background OS delivery via registered UnifiedPush endpoint URL stored in `notification_devices`. |
| **Optional Intelligence** | Separate Dockerized FastAPI service (`services/intelligence-api`) | Isolated failure domain. Core reporting, dispatch, verification, and analytics never depend on ML availability or latency. |

## 3. Environment Isolation Strategy

Three strictly isolated environments must exist prior to pilot launch:

1. **Local / Development (`dev`)**: Local Supabase stack (`npx supabase start` via Docker) + clearly labeled synthetic fixtures (`supabase/seed/`). Never connects to staging or production credentials.
2. **Staging (`staging`)**: Dedicated Supabase cloud project mirroring production migrations, Edge Functions, and `pg_cron` schedules; hosts synthetic/QA load tests (`k6`) and backup restoration drills.
3. **Production / Authorized Pilot (`prod`)**: Dedicated Supabase cloud project with strict MFA for privileged operators, automated PITR/daily logical backups + separate Storage media backups, Sentry error tracking, and verified KMC boundary data.

## 4. Network & Failure Resilience

- **Weak Networks (Mobile)**: Citizen and Staff Flutter apps compress images locally (target <= 1 MB JPEG/WebP), attach client-generated `idempotency_key` UUIDs, store drafts/actions in encrypted-at-rest or protected Drift/SQLite storage, and retry uploads with jittered exponential backoff.
- **Database / Storage / Notification Outage Isolation**:
  - If **Storage** fails during upload, metadata draft remains safely persisted on-device and report submission is held until media confirms or explicitly handled without orphan records.
  - If **Notification providers** (Email/APNs/UnifiedPush) fail, business transactions still succeed; `notification_outbox` retries with exponential backoff and dead-letter alerting (`system_incidents`).
  - If **Intelligence API** fails or times out, advisory fields remain null (`ai_suggestion_status = 'unavailable'`) and human review proceeds normally.
