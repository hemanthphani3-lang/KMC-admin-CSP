# Offline Synchronization Architecture — Citizen & Sanitation Staff Apps

Both Flutter applications use **Drift (SQLite)** for durable local persistence, because mobile networks in field wards are intermittent and low-end Android devices frequently suspend background tasks.

## 1. Citizen App Offline Strategy (`apps/citizen-app`)

### Local Drift Tables
- `draft_reports`: Stores category, description, landmark, original GPS coordinates, accuracy, manual pin coordinates, local photo file path, `idempotency_key` (UUID v4 generated once when draft starts), and `draft_status` (`editing`, `queued_submission`, `uploading_media`, `submitting_report`, `submitted`, `failed_retryable`).
- `cached_reports`: Read-through cache of user's submitted complaints and status timeline for offline viewing.

### Citizen Draft & Submission Rules
1. **Idempotency**: A `draft_report` generates its `idempotency_key` before first submission attempt. If the app terminates mid-upload or network drops after the server accepted the request, retrying sends the exact same `idempotency_key` and receives the existing `tracking_number` (`200 OK / duplicate_noop`) rather than creating a second report.
2. **Interrupted Image Upload**: Media upload uses a signed PUT URL to `report-media-private`. If upload fails before report finalization, the local file remains referenced in `draft_reports` and resumes cleanly on retry.
3. **Storage & Size Hygiene**: Photos are compressed locally (`<= 1 MB`, `JPEG`/`WebP`), validated against allowed MIME/byte limits before upload, and cleaned from app cache only after server confirmation.

---

## 2. Staff App Offline Synchronization Engine (`apps/staff-app`)

The Staff App implements an explicit, inspectable, durable offline action queue—never silent background magic that drops work or hides stale assignments.

### Local Drift Tables
- `cached_assignments`: Latest known snapshot (`assignment_id`, `report_id`, `assignment_version`, `report_version`, `status`, `ward_id`, cached coordinates/description, `synced_at`).
- `local_task_drafts`: In-progress checklist states and completion notes keyed by `assignment_id`.
- `pending_media_uploads`: Local evidence photos (`id`, `assignment_id`, `evidence_phase`, `local_file_path`, `sha256_hash`, `captured_lat`, `captured_lng`, `captured_accuracy_m`, `device_captured_at`, `remote_storage_path`, `upload_state`, `retry_count`, `next_retry_at`, `last_error`).
- `pending_actions`: Ordered mutation queue (`client_operation_id` UUID, `action_type`, `assignment_id`, `report_id`, `expected_assignment_version`, `payload_json`, `dependency_action_id`, `sync_state`, `retry_count`, `next_retry_at`, `last_error`).
- `sync_history_logs`: Local visibility ledger matching server `sync_operations`.

### Synchronization Lifecycle

```mermaid
sequenceDiagram
    participant Worker as "Sanitation Worker (Offline)"
    participant Drift as "Drift SQLite Queues"
    participant Sync as "Sync Engine"
    participant Edge as "Edge Function: sync-staff-operation"
    participant DB as "PostgreSQL (Authoritative)"

    Worker->>Drift: "1. Start cleanup / Capture before & after photos / Checklist"
    Drift-->>Worker: "Marked Pending Sync (UI badge visible)"
    Note over Sync: "Connectivity restored or user taps Sync Now"
    Sync->>Edge: "2. Request signed upload URLs for pending_media_uploads"
    Edge->>DB: "Verify worker active + assignment is_current=true"
    alt Assignment Revoked or Worker Suspended
        DB-->>Edge: "409 STALE_ASSIGNMENT / 403 ACCOUNT_SUSPENDED"
        Edge-->>Sync: "Rejection response"
        Sync->>Drift: "Mark action rejected_stale + surface alert to worker"
    else Authorized Active Assignment
        Edge-->>Sync: "Short-lived signed upload URLs"
        Sync->>Edge: "3. Upload compressed media + confirm SHA-256"
        Sync->>Edge: "4. Submit pending_actions with client_operation_id & expected_version"
        Edge->>DB: "Insert sync_operations + transition state atomically"
        DB-->>Edge: "200 accepted (or duplicate_noop)"
        Edge-->>Sync: "Confirmed server state + server_time"
        Sync->>Drift: "Mark synced + refresh cached_assignments"
    end
```

## 3. Conflict Detection & Edge-Case Rules

1. **Stale Assignment Rejection**: If a supervisor reassigned or revoked `assignment_id` while the worker was offline (`assignments.is_current = false` or `assigned_worker_id <> auth.uid()`), the backend rejects the queued completion with HTTP `409 Conflict` (`error_code = 'STALE_ASSIGNMENT'`), logs an entry in `sync_operations` (`rejected_stale_assignment`), and the app displays an explicit banner explaining the assignment was reassigned/revoked. Offline completions **never** overwrite a reassigned task.
2. **Two Devices Acting on One Assignment**: Optimistic concurrency on `assignments.version` and `waste_reports.version` ensures the first accepted sync succeeds (`version` increments) and the second device receives `409 VERSION_CONFLICT` (`rejected_conflict`), forcing state refresh.
3. **Idempotent Retries**: Every action carries a deterministic `client_operation_id` UUID stored in `sync_operations(user_id, client_operation_id)`. Network timeouts on retry safely return `duplicate_noop` with the original outcome.
4. **Exponential Backoff**: Failed transient uploads/actions retry at `min(30s * 2^retry_count + jitter, 15m)`. Permanent `4xx` errors (`STALE_ASSIGNMENT`, `ACCOUNT_SUSPENDED`, `VALIDATION_ERROR`) stop auto-retrying immediately and surface actionable UI state.
5. **Incorrect Device Clock**: `task_evidence` records **both** `device_captured_at` (client) and `server_received_at` (`now()`). Sync responses return `server_now` so `device_registrations.last_server_clock_offset_ms` records clock skew; SLA calculations and state transitions strictly use **server timestamps**, never device clocks.
6. **Logout Guard**: Attempting to sign out while `pending_actions` or `pending_media_uploads` contains unsynced items warns the user explicitly ("Unsynced offline work exists — sync before logging out or retain encrypted local queue bound to your user ID"). Local SQLite rows are always partitioned by `user_id` and never exposed across accounts on shared devices.
7. **OS Background Restrictions**: Android Doze / manufacturer battery limits (Xiaomi, Vivo, Realme, Samsung) and iOS background task caps are respected; the app uses explicit foreground sync on app resume, connectivity regain listener while foregrounded, optional best-effort `WorkManager` periodic task where OS permits, and a visible **Pending Synchronization** screen so users never assume background sync is infallible.
8. **Local Storage Protection**: Auth tokens/refresh tokens and SQLite encryption key material (if SQLCipher/app-level protection is enabled) are kept in `flutter_secure_storage` (Android Keystore / iOS Keychain), never SharedPreferences.
