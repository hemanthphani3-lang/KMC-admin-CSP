# KMC Clean City

> **Project Status & Disclaimer**: KMC Clean City is a civic-technology Community Service Project engineered for the Kakinada Municipal Corporation (KMC) sanitation and solid-waste management domain. It is **not** currently an officially endorsed, adopted, or production-deployed KMC system. Any municipal deployment requires formal administrative authorization, verified official ward GIS boundaries, and municipal operational governance.

## Overview

KMC Clean City is a multi-application civic operations platform built around a single secured **Supabase** backend (PostgreSQL, PostGIS, Supabase Auth, Row Level Security, Storage, Edge Functions, and selective Realtime):

1. **KMC Admin Website** (`apps/admin-web`) — React, TypeScript, Vite, Tailwind CSS, shadcn/ui, TanStack Query, MapLibre GL JS. Used by municipal leadership, sanitation officers, ward officers, supervisors, and system administrators for complaint triage, verification, duplicate linking, workforce assignment, GIS control room monitoring, SLA escalation, and operational analytics.
2. **Public Citizen Mobile Application** (`apps/citizen-app`) — Android-first Flutter/Dart application using Riverpod, `go_router`, `dio`, Drift (SQLite), and `flutter_secure_storage`. Enables verified citizens to submit geotagged waste reports with offline draft durability, track server-assigned tracking numbers, and view status timelines.
3. **Sanitation Staff Mobile Application** (`apps/staff-app`) — Separate Android-first Flutter/Dart application with durable offline synchronization via Drift/SQLite, persistent action and media upload queues, exponential backoff, optimistic concurrency, and stale-assignment rejection. Used by sanitation workers and field supervisors for task execution and before/after evidence capture.
4. **Optional Intelligence Service** (`services/intelligence-api`) — Decoupled Python/FastAPI service for future research (waste image categorization suggestions, duplicate similarity hints, hotspot forecasting). Core complaint reporting and sanitation workflows operate independently if this service is offline or disabled.

## Non-Negotiable Architecture Principles

- **Single Backend Truth**: PostgreSQL (via Supabase) is the authoritative system of record. No Firebase services are used anywhere.
- **Zero Client Trust**: Roles, ward assignments, team memberships, and complaint state transitions are enforced server-side via PostgreSQL RLS policies, `SECURITY DEFINER` RPCs, and Supabase Edge Functions.
- **Transactional Outbox**: Business state transitions and notification events commit atomically inside the same PostgreSQL transaction; workers dispatch in-app, email, APNs (iOS), and non-Firebase Android push (UnifiedPush) deliveries idempotently.
- **No Unverified Municipal Data**: Official KMC ward boundaries, staff rosters, and localities are never fabricated. Unverified boundaries are explicitly marked `unconfirmed`.
- **Phased Verification**: Development strictly follows Phases 0–8 with automated database (pgTAP), unit, integration, and load (k6) testing.

## Monorepo Structure

```text
apps/
  admin-web/              # Municipal Admin & GIS Control Room (React + TS + Vite)
  citizen-app/            # Public Citizen Reporting App (Flutter)
  staff-app/              # Sanitation Workforce App with Offline Sync (Flutter)
services/
  intelligence-api/       # Optional FastAPI ML/Research service (Dockerized)
packages/
  api-contracts/          # Shared OpenAPI / Edge Function / RPC contracts & error codes
  shared-types/           # Shared domain enums, statuses, roles, DTOs
  validation-schemas/     # Shared Zod schemas & cross-platform validation rules
supabase/
  migrations/             # Ordered PostgreSQL + PostGIS + RLS SQL migrations
  functions/              # Supabase Edge Functions (Deno/TypeScript)
  tests/                  # pgTAP schema, state machine, and RLS authorization tests
  seed/                   # Explicitly labeled synthetic development fixtures only
infrastructure/           # CI/CD workflows, Dockerfiles, k6 load tests, observability configs
docs/                     # Architecture, ERD, security, workflow, operations, and test docs
```

## Documentation Index

| Area | Document |
| :--- | :--- |
| Assessment & Backlog | [Repository Assessment, KMC Assumptions & Backlog](docs/architecture/repository-assessment-and-kmc-assumptions.md) |
| System Architecture | [System Architecture](docs/architecture/system-architecture.md) |
| App Architecture | [Application Architecture](docs/architecture/application-architecture.md) |
| Database ERD | [Database ERD](docs/database/erd.md) |
| Schema Reference | [Schema Reference](docs/database/schema-reference.md) |
| API & Event Contracts | [API Contracts](docs/api/api-contracts.md) |
| Authorization Matrix | [Authorization Matrix](docs/security/authorization-matrix.md) |
| Threat Model | [Threat Model](docs/security/threat-model.md) |
| State Machine | [Complaint State Machine](docs/workflows/complaint-state-machine.md) |
| Offline Synchronization | [Offline Sync Design](docs/workflows/offline-sync.md) |
| Deployment | [Deployment Runbook](docs/operations/deployment.md) |
| Backup & Recovery | [Backup and Recovery](docs/operations/backup-and-recovery.md) |
| Monitoring | [Monitoring & Reliability](docs/operations/monitoring.md) |
| Testing | [Test Strategy](docs/testing/test-strategy.md) |
| Research | [Research Methodology](docs/research/research-methodology.md) |

## Development Phases

- **Phase 0**: Requirements, workflow discovery, and architecture documentation *(in progress)*
- **Phase 1**: Monorepo scaffold, Supabase schema, migrations, Auth, RLS, and pgTAP tests
- **Phase 2**: Admin website, complaint operations, and MapLibre/PostGIS GIS Control Room
- **Phase 3**: Public Citizen Flutter application
- **Phase 4**: Sanitation Staff Flutter application and offline synchronization engine
- **Phase 5**: Cleanup evidence verification, notification outbox, SLA escalations, and scheduled jobs
- **Phase 6**: Operational analytics, monitoring, audit logs, and backup restoration verification
- **Phase 7**: Optional intelligence service and research evaluation
- **Phase 8**: Security review, k6 load testing, release preparation, and authorized pilot readiness
