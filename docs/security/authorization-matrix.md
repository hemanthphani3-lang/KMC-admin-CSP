# Authorization Matrix — KMC Clean City

Authorization is enforced in **PostgreSQL Row Level Security (RLS)** and **trusted server-side functions** (`SECURITY DEFINER` RPCs and Supabase Edge Functions). Client UI visibility is strictly advisory; direct PostgREST or RPC calls violating this matrix are rejected at the database layer.

## 1. Global Security Invariants

1. **Active Account Gate**: Every sensitive policy checks `private.is_active_verified_user()` (`profiles.account_status = 'active'` and verified auth email). Suspended (`suspended`), deactivated (`deactivated`), or anonymized (`anonymized`) accounts are blocked from all mutations and private reads.
2. **Authoritative Role Lookup**: Roles and scopes (`ward_id`, `team_id`) are queried exclusively from `public.user_roles` (`is_active = true AND revoked_at IS NULL`). JWT metadata or client parameters are never trusted.
3. **Self-Modification Prevention**: Users cannot insert, update, or delete rows in `user_roles`, `staff_invitations`, `audit_logs`, or `service_targets` for themselves unless explicitly authorized (`super_admin` changes are still logged to `audit_logs`).
4. **No Worker Self-Resolution**: `sanitation_worker` cannot execute `awaiting_verification -> resolved` under any circumstance.

---

## 2. Role-Permission Matrix

Legend: **All** = Citywide across all wards | **Ward** = Restricted to `user_roles.ward_id` | **Team** = Restricted to supervised/member `team_id` | **Own** = Created by or assigned to `auth.uid()` | **—** = Denied (`403` / RLS empty)

| Capability / Resource | `super_admin` | `commissioner` | `sanitation_officer` | `ward_officer` | `supervisor` | `sanitation_worker` | `citizen` |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Access Admin Web** | Yes | Yes | Yes | Yes | Yes (Ops/Verify view) | **Denied** | **Denied** |
| **Access Staff Mobile App** | — (Admin only) | — | — | — | Yes | Yes | **Denied** |
| **Access Citizen Mobile App** | — | — | — | — | — | — | Yes (Verified) |
| **Public Self-Registration** | **Never** | **Never** | **Never** | **Never** | **Never** | **Never** | Yes (Role locked) |
| **Invite Staff (`ward_officer`, `supervisor`, `worker`)** | All | All | All | **Denied** | **Denied** | **Denied** | **Denied** |
| **Invite `commissioner` / `sanitation_officer`** | All | **Denied** | **Denied** | **Denied** | **Denied** | **Denied** | **Denied** |
| **Provision `super_admin`** | Controlled CLI / Existing `super_admin` audited | **Denied** | **Denied** | **Denied** | **Denied** | **Denied** | **Denied** |
| **Suspend / Reactivate / Revoke Sessions** | All | All (Non-`super_admin`) | Staff & Citizens | **Denied** | **Denied** | **Denied** | **Denied** |
| **Transfer Staff Ward / Team** | All | All | All | **Denied** | **Denied** | **Denied** | **Denied** |
| **Manage Wards / Boundary Versions / Localities** | All | Read + Approve Official | Read + Propose | Read (Ward) | Read (Ward) | Read (Assigned Ward) | Read (Active Ward Names) |
| **Configure `service_targets` / SLA / System Config** | All (Audited) | All (Audited) | Read | Read | Read | **Denied** | **Denied** |
| **Submit Waste Report** | — | — | — | — | — | — | Own (Verified) |
| **Read Private `waste_reports` & `report_media`** | All | All | All | Ward | Ward / Team | Assigned Tasks Only | Own Only |
| **Read Public Anonymized Map (`get_public_nearby_approved_reports`)** | All | All | All | All | All | All | Approved/Sanitized Only |
| **Triage (`submitted -> under_review -> verified / rejected`)** | All | All | All | Ward | **Denied** | **Denied** | **Denied** |
| **Link Duplicates (`verified -> duplicate`)** | All | All | All | Ward | **Denied** | **Denied** | **Denied** |
| **Assign / Reassign / Revoke Tasks** | All | All | All | Ward | Team / Ward | **Denied** | **Denied** |
| **Start Cleanup / Submit Checklist & Evidence** | **Denied** (Use ops override only if audited) | **Denied** | **Denied** | **Denied** | Assigned Team | Own Active Assignment | **Denied** |
| **Verify Cleanup (`awaiting_verification -> resolved / rework_required`)** | All | All | All | Ward | Team / Ward (Not own submission) | **Denied** | **Denied** |
| **Reopen Resolved Complaint (`resolved -> reopened`)** | All | All | All | Ward | Ward | **Denied** | Own (Within Window) |
| **View Operational Analytics** | All | All | All | Ward Scoped | Team/Ward Scoped | **Denied** | **Denied** |
| **Export Reports (CSV/JSON, Audited)** | All | All | All | Ward Scoped | **Denied** | **Denied** | **Denied** |
| **View `audit_logs`, `data_access_logs`, `system_incidents`** | All | Read All | Read Ops Audit | **Denied** | **Denied** | **Denied** | **Denied** |
| **Review `data_subject_requests`** | All | All | **Denied** | **Denied** | **Denied** | **Denied** | Own Only (Create/Read) |

---

## 3. PostgreSQL RLS Helper Functions (`private` schema)

Implemented with `SECURITY DEFINER`, `SET search_path = public, pg_temp`, and `STABLE` volatility:

- `private.is_active_user()` -> Checks `auth.uid() IS NOT NULL` and `profiles.account_status = 'active'`.
- `private.has_any_role(p_roles app_role[])` -> Checks active `user_roles` matching `p_roles`.
- `private.has_citywide_ops_role()` -> True if user has active `super_admin`, `commissioner`, or `sanitation_officer`.
- `private.can_access_ward(p_ward_id uuid)` -> True if `has_citywide_ops_role()` OR user holds active `ward_officer` / `supervisor` role for `p_ward_id`.
- `private.is_assigned_worker_for_report(p_report_id uuid)` -> True if an active `assignments` row (`is_current = true`) assigns `auth.uid()` (or active supervised team for `supervisor`).
- `private.is_report_owner(p_report_id uuid)` -> True if `waste_reports.reporter_id = auth.uid()`.
