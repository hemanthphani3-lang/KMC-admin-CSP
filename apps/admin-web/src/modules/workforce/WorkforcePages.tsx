import React, { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useForm } from "react-hook-form";
import { zodResolver } from "@hookform/resolvers/zod";
import { z } from "zod";
import { STAFF_AND_ADMIN_ROLES, type AppRole } from "@kmc/shared-types";
import { getSupabaseClient, invokeEdgeFunction } from "@/lib/supabase";
import { useSanitationTeams, useWards, useWasteReports } from "@/lib/queries";
import { formatDateTime, ROLE_LABELS, STATUS_BADGE_CLASSES, STATUS_LABELS } from "@/lib/utils";
import {
  Alert,
  Badge,
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  DataState,
  Input,
  Select,
} from "@/components/ui/primitives";

const inviteFormSchema = z.object({
  fullName: z.string().trim().min(2, "Full name is required"),
  email: z.string().trim().email("Valid official email required"),
  phone: z.string().trim().min(8, "Phone number required"),
  employeeId: z.string().trim().min(2, "Employee ID required"),
  role: z.enum([
    "commissioner",
    "sanitation_officer",
    "ward_officer",
    "supervisor",
    "sanitation_worker",
    "super_admin",
  ]),
  assignedWardId: z.string().optional(),
  assignedTeamId: z.string().optional(),
  expiresInHours: z.coerce.number().int().min(1).max(168),
});

export function StaffManagementPage() {
  const qc = useQueryClient();
  const wardsQuery = useWards();
  const teamsQuery = useSanitationTeams();
  const [statusMsg, setStatusMsg] = useState<string | null>(null);
  const [issuedTokenInfo, setIssuedTokenInfo] = useState<string | null>(null);

  const invitationsQuery = useQuery({
    queryKey: ["staff-invitations"],
    queryFn: async () => {
      const { data, error } = await getSupabaseClient()
        .from("staff_invitations")
        .select("id, full_name, email, employee_id, role, status, expires_at, resend_count, created_at")
        .order("created_at", { ascending: false });
      if (error) throw new Error(error.message);
      return data ?? [];
    },
  });

  const staffUsersQuery = useQuery({
    queryKey: ["staff-users"],
    queryFn: async () => {
      const { data, error } = await getSupabaseClient()
        .from("user_roles")
        .select("id, user_id, role, ward_id, team_id, is_active, profiles!user_roles_user_id_fkey(full_name, email, employee_id, account_status)")
        .eq("is_active", true)
        .neq("role", "citizen");
      if (error) throw new Error(error.message);
      return data ?? [];
    },
  });

  const form = useForm<z.infer<typeof inviteFormSchema>>({
    resolver: zodResolver(inviteFormSchema),
    defaultValues: {
      fullName: "",
      email: "",
      phone: "",
      employeeId: "",
      role: "sanitation_worker",
      expiresInHours: 72,
    },
  });

  const inviteMutation = useMutation({
    mutationFn: (values: z.infer<typeof inviteFormSchema>) =>
      invokeEdgeFunction<{ invitation_id: string; one_time_invite_token: string }>(
        "provision-staff-invite",
        {
          ...values,
          assignedWardId: values.assignedWardId || undefined,
          assignedTeamId: values.assignedTeamId || undefined,
        }
      ),
    onSuccess: (res) => {
      setStatusMsg(`Staff invitation created (${res.invitation_id}).`);
      setIssuedTokenInfo(
        `One-time activation token (deliver securely to invitee): ${res.one_time_invite_token}`
      );
      form.reset();
      void qc.invalidateQueries({ queryKey: ["staff-invitations"] });
    },
    onError: (err) => setStatusMsg(err instanceof Error ? err.message : "Failed to provision invite."),
  });

  const manageInviteMutation = useMutation({
    mutationFn: (payload: { invitationId: string; action: "resend" | "cancel" }) =>
      invokeEdgeFunction("manage-staff-invitation", payload),
    onSuccess: () => {
      setStatusMsg("Invitation updated.");
      void qc.invalidateQueries({ queryKey: ["staff-invitations"] });
    },
    onError: (err) => setStatusMsg(err instanceof Error ? err.message : "Failed to update invite."),
  });

  const manageUserMutation = useMutation({
    mutationFn: (payload: {
      targetUserId: string;
      action: "suspend" | "activate" | "revoke_sessions" | "transfer_ward";
      reason: string;
      newWardId?: string;
    }) => invokeEdgeFunction("manage-user-account", payload),
    onSuccess: (_res, vars) => {
      setStatusMsg(`User action '${vars.action}' applied and audited.`);
      void qc.invalidateQueries({ queryKey: ["staff-users"] });
    },
    onError: (err) => setStatusMsg(err instanceof Error ? err.message : "Account action failed."),
  });

  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-xl font-semibold text-slate-900">Staff Provisioning & Management</h1>
        <p className="text-xs text-slate-500">
          Authorized invitation provisioning, expiry/cancellation, suspension, session revocation, and ward transfer.
        </p>
      </div>

      {statusMsg && <Alert variant="info">{statusMsg}</Alert>}
      {issuedTokenInfo && <Alert variant="warning">{issuedTokenInfo}</Alert>}

      <Card>
        <CardHeader>
          <CardTitle>Issue Staff Invitation</CardTitle>
        </CardHeader>
        <CardContent>
          <form
            onSubmit={form.handleSubmit((vals) => inviteMutation.mutate(vals))}
            className="grid gap-3 md:grid-cols-3"
          >
            <Input placeholder="Full Name" {...form.register("fullName")} />
            <Input type="email" placeholder="Official Email" {...form.register("email")} />
            <Input placeholder="Phone (+91...)" {...form.register("phone")} />
            <Input placeholder="Employee Identifier" {...form.register("employeeId")} />
            <Select aria-label="Staff role" {...form.register("role")}>
              {STAFF_AND_ADMIN_ROLES.map((r) => (
                <option key={r} value={r}>
                  {ROLE_LABELS[r as AppRole]}
                </option>
              ))}
            </Select>
            <Select aria-label="Assigned Ward" {...form.register("assignedWardId")}>
              <option value="">No specific ward / Citywide</option>
              {(wardsQuery.data ?? []).map((w) => (
                <option key={w.id} value={w.id}>
                  {w.ward_code} — {w.ward_name_en}
                </option>
              ))}
            </Select>
            <Select aria-label="Assigned Team" {...form.register("assignedTeamId")}>
              <option value="">No sanitation team</option>
              {(teamsQuery.data ?? []).map((t) => (
                <option key={t.id} value={t.id}>
                  {t.team_code} — {t.team_name}
                </option>
              ))}
            </Select>
            <Input
              type="number"
              placeholder="Expiry Hours (72)"
              {...form.register("expiresInHours")}
            />
            <Button type="submit" disabled={inviteMutation.isPending}>
              Send Staff Invite
            </Button>
          </form>
        </CardContent>
      </Card>

      <Card>
        <CardHeader>
          <CardTitle>Pending & Historical Invitations</CardTitle>
        </CardHeader>
        <CardContent>
          <DataState
            isLoading={invitationsQuery.isLoading}
            error={invitationsQuery.error}
            isEmpty={(invitationsQuery.data?.length ?? 0) === 0}
            emptyTitle="No staff invitations found"
          >
            <table className="w-full text-left text-xs">
              <thead className="border-b border-slate-200 text-slate-500">
                <tr>
                  <th className="py-2 pr-3">Name / Email</th>
                  <th className="py-2 pr-3">Emp ID</th>
                  <th className="py-2 pr-3">Role</th>
                  <th className="py-2 pr-3">Status</th>
                  <th className="py-2 pr-3">Expires</th>
                  <th className="py-2">Actions</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100 tabular-nums">
                {(invitationsQuery.data ?? []).map((inv) => (
                  <tr key={inv.id}>
                    <td className="py-2 pr-3">
                      <p className="font-medium text-slate-900">{inv.full_name}</p>
                      <p className="text-slate-500">{inv.email}</p>
                    </td>
                    <td className="py-2 pr-3 font-mono">{inv.employee_id}</td>
                    <td className="py-2 pr-3">{ROLE_LABELS[inv.role as AppRole]}</td>
                    <td className="py-2 pr-3">
                      <Badge>{inv.status}</Badge>
                    </td>
                    <td className="py-2 pr-3">{formatDateTime(inv.expires_at)}</td>
                    <td className="flex gap-2 py-2">
                      {inv.status === "pending" && (
                        <>
                          <Button
                            size="sm"
                            variant="outline"
                            onClick={() =>
                              manageInviteMutation.mutate({ invitationId: inv.id, action: "resend" })
                            }
                          >
                            Resend
                          </Button>
                          <Button
                            size="sm"
                            variant="danger"
                            onClick={() =>
                              manageInviteMutation.mutate({ invitationId: inv.id, action: "cancel" })
                            }
                          >
                            Cancel
                          </Button>
                        </>
                      )}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </DataState>
        </CardContent>
      </Card>

      <Card>
        <CardHeader>
          <CardTitle>Active Workforce Accounts</CardTitle>
        </CardHeader>
        <CardContent>
          <DataState
            isLoading={staffUsersQuery.isLoading}
            error={staffUsersQuery.error}
            isEmpty={(staffUsersQuery.data?.length ?? 0) === 0}
            emptyTitle="No staff accounts provisioned"
          >
            <table className="w-full text-left text-xs">
              <thead className="border-b border-slate-200 text-slate-500">
                <tr>
                  <th className="py-2 pr-3">Staff Member</th>
                  <th className="py-2 pr-3">Role</th>
                  <th className="py-2 pr-3">Account Status</th>
                  <th className="py-2">Controls</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100">
                {(staffUsersQuery.data ?? []).map((u) => {
                  const prof = (u as unknown as { profiles?: { full_name: string; email: string; account_status: string } }).profiles;
                  const isSuspended = prof?.account_status === "suspended";
                  return (
                    <tr key={u.id}>
                      <td className="py-2 pr-3">
                        <p className="font-medium">{prof?.full_name ?? u.user_id}</p>
                        <p className="text-slate-500">{prof?.email}</p>
                      </td>
                      <td className="py-2 pr-3">{ROLE_LABELS[u.role as AppRole]}</td>
                      <td className="py-2 pr-3">
                        <Badge>{prof?.account_status ?? "unknown"}</Badge>
                      </td>
                      <td className="flex flex-wrap gap-2 py-2">
                        <Button
                          size="sm"
                          variant={isSuspended ? "secondary" : "danger"}
                          onClick={() =>
                            manageUserMutation.mutate({
                              targetUserId: u.user_id,
                              action: isSuspended ? "activate" : "suspend",
                              reason: isSuspended ? "Administrative reactivation" : "Administrative suspension",
                            })
                          }
                        >
                          {isSuspended ? "Reactivate" : "Suspend"}
                        </Button>
                        <Button
                          size="sm"
                          variant="outline"
                          onClick={() =>
                            manageUserMutation.mutate({
                              targetUserId: u.user_id,
                              action: "revoke_sessions",
                              reason: "Security session revocation",
                            })
                          }
                        >
                          Revoke Sessions
                        </Button>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </DataState>
        </CardContent>
      </Card>
    </div>
  );
}

interface FieldStaffRow {
  user_id: string;
  role: AppRole;
  ward_id: string | null;
  team_id: string | null;
  profiles?: {
    full_name?: string | null;
    email?: string | null;
    employee_id?: string | null;
    account_status?: string | null;
  } | null;
}

interface TeamMemberRow {
  id: string;
  team_id: string;
  user_id: string;
  member_role: "supervisor" | "sanitation_worker";
  is_active: boolean;
  joined_at: string;
  profiles?: {
    full_name?: string | null;
    email?: string | null;
    employee_id?: string | null;
  } | null;
}

function formatStaffLabel(row: {
  role?: string | null;
  profiles?: {
    full_name?: string | null;
    email?: string | null;
    employee_id?: string | null;
  } | null;
}): string {
  const name = row.profiles?.full_name || row.profiles?.email || "Unnamed Staff";
  const email = row.profiles?.email ? ` (${row.profiles.email})` : "";
  const emp = row.profiles?.employee_id ? ` · ${row.profiles.employee_id}` : "";
  const roleLabel = row.role ? ` — ${ROLE_LABELS[row.role as AppRole] ?? row.role}` : "";
  return `${name}${email}${emp}${roleLabel}`;
}

function useFieldStaffRoster() {
  return useQuery({
    queryKey: ["field-staff-roster"],
    queryFn: async (): Promise<FieldStaffRow[]> => {
      const { data, error } = await getSupabaseClient()
        .from("user_roles")
        .select(
          "user_id, role, ward_id, team_id, profiles!user_roles_user_id_fkey(full_name, email, employee_id, account_status)"
        )
        .eq("is_active", true)
        .in("role", ["sanitation_worker", "supervisor"]);
      if (error) throw new Error(error.message);
      const rows = (data ?? []) as unknown as FieldStaffRow[];
      const deduped = new Map<string, FieldStaffRow>();
      for (const row of rows) {
        if (row.profiles?.account_status && row.profiles.account_status !== "active") {
          continue;
        }
        const existing = deduped.get(row.user_id);
        if (!existing || row.role === "supervisor") {
          deduped.set(row.user_id, row);
        }
      }
      return Array.from(deduped.values());
    },
  });
}

export function TeamsManagementPage() {
  const qc = useQueryClient();
  const teamsQuery = useSanitationTeams();
  const wardsQuery = useWards();
  const fieldStaffQuery = useFieldStaffRoster();

  const [teamCode, setTeamCode] = useState("");
  const [teamName, setTeamName] = useState("");
  const [wardId, setWardId] = useState("");
  const [selectedTeamId, setSelectedTeamId] = useState("");
  const [memberUserId, setMemberUserId] = useState("");
  const [memberRole, setMemberRole] = useState<"sanitation_worker" | "supervisor">(
    "sanitation_worker"
  );
  const [statusMsg, setStatusMsg] = useState<string | null>(null);
  const [errMsg, setErrMsg] = useState<string | null>(null);

  const teams = teamsQuery.data ?? [];
  const activeTeamId =
    selectedTeamId && teams.some((t) => t.id === selectedTeamId)
      ? selectedTeamId
      : teams[0]?.id ?? "";
  const selectedTeam = teams.find((t) => t.id === activeTeamId) ?? null;

  const membersQuery = useQuery({
    queryKey: ["team-members", activeTeamId],
    enabled: Boolean(activeTeamId),
    queryFn: async (): Promise<TeamMemberRow[]> => {
      const { data, error } = await getSupabaseClient()
        .from("team_members")
        .select(
          "id, team_id, user_id, member_role, is_active, joined_at, profiles!team_members_user_id_fkey(full_name, email, employee_id)"
        )
        .eq("team_id", activeTeamId)
        .eq("is_active", true)
        .order("joined_at", { ascending: true });
      if (error) throw new Error(error.message);
      return (data ?? []) as unknown as TeamMemberRow[];
    },
  });

  const createTeamMutation = useMutation({
    mutationFn: async () => {
      const { data, error } = await getSupabaseClient()
        .from("sanitation_teams")
        .insert({
          team_code: teamCode.trim(),
          team_name: teamName.trim(),
          ward_id: wardId,
        })
        .select("id")
        .single();
      if (error) throw new Error(error.message);
      return (data as { id?: string } | null) ?? null;
    },
    onSuccess: (created) => {
      setTeamCode("");
      setTeamName("");
      setErrMsg(null);
      setStatusMsg("Sanitation team created. Add workers or a supervisor below.");
      if (created?.id) {
        setSelectedTeamId(created.id);
      }
      void qc.invalidateQueries({ queryKey: ["sanitation-teams"] });
    },
    onError: (err) => {
      setStatusMsg(null);
      setErrMsg(err instanceof Error ? err.message : "Failed to create team.");
    },
  });

  const memberMutation = useMutation({
    mutationFn: async (vars: {
      userId: string;
      role: "sanitation_worker" | "supervisor";
      action: "add" | "remove";
    }) => {
      if (!activeTeamId) {
        throw new Error("Select a sanitation team first.");
      }
      const { error } = await getSupabaseClient().rpc("manage_team_member", {
        p_team_id: activeTeamId,
        p_user_id: vars.userId,
        p_member_role: vars.role,
        p_action: vars.action,
      });
      if (error) {
        if (/manage_team_member|Could not find the function/i.test(error.message)) {
          throw new Error(
            `${error.message} — Apply supabase/migrations/202612020017_team_members_management_and_grants.sql in Supabase SQL Editor first.`
          );
        }
        throw new Error(error.message);
      }
      return vars.action;
    },
    onSuccess: (action) => {
      setErrMsg(null);
      setStatusMsg(
        action === "add"
          ? "Staff member added to team roster and synced with worker portal."
          : "Staff member removed from active team roster."
      );
      if (action === "add") {
        setMemberUserId("");
      }
      void qc.invalidateQueries({ queryKey: ["team-members", activeTeamId] });
      void qc.invalidateQueries({ queryKey: ["sanitation-teams"] });
      void qc.invalidateQueries({ queryKey: ["field-staff-roster"] });
      void qc.invalidateQueries({ queryKey: ["staff-users"] });
    },
    onError: (err) => {
      setStatusMsg(null);
      setErrMsg(err instanceof Error ? err.message : "Failed to update team roster.");
    },
  });

  const activeMemberIds = new Set((membersQuery.data ?? []).map((m) => m.user_id));

  return (
    <div className="space-y-5">
      <div>
        <h1 className="text-xl font-semibold text-slate-900">Sanitation Team Management</h1>
        <p className="text-xs text-slate-500">
          Create ward-bound sanitation squads, select a team below, and assign active staff or supervisors to its roster.
        </p>
      </div>

      {statusMsg && <Alert variant="success">{statusMsg}</Alert>}
      {errMsg && <Alert variant="error">{errMsg}</Alert>}

      <Card>
        <CardHeader>
          <CardTitle>Create Sanitation Team</CardTitle>
        </CardHeader>
        <CardContent className="grid gap-3 sm:grid-cols-4">
          <Input placeholder="Team Code (e.g. W01-ALPHA)" value={teamCode} onChange={(e) => setTeamCode(e.target.value)} />
          <Input placeholder="Team Name" value={teamName} onChange={(e) => setTeamName(e.target.value)} />
          <Select aria-label="Team ward" value={wardId} onChange={(e) => setWardId(e.target.value)}>
            <option value="">Select ward...</option>
            {(wardsQuery.data ?? []).map((w) => (
              <option key={w.id} value={w.id}>
                {w.ward_code} — {w.ward_name_en}
              </option>
            ))}
          </Select>
          <Button
            disabled={!teamCode.trim() || !teamName.trim() || !wardId || createTeamMutation.isPending}
            onClick={() => createTeamMutation.mutate()}
          >
            Create Team
          </Button>
        </CardContent>
      </Card>

      <Card>
        <CardContent>
          <DataState
            isLoading={teamsQuery.isLoading}
            error={teamsQuery.error}
            isEmpty={teams.length === 0}
            emptyTitle="No sanitation teams created yet"
          >
            <table className="w-full text-left text-xs">
              <thead className="border-b border-slate-200 text-slate-500">
                <tr>
                  <th className="py-2 pr-3">Code</th>
                  <th className="py-2 pr-3">Name</th>
                  <th className="py-2 pr-3">Ward</th>
                  <th className="py-2 pr-3">Status</th>
                  <th className="py-2">Roster</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100">
                {teams.map((t) => {
                  const ward = (t as unknown as { wards?: { ward_code: string; ward_name_en: string } }).wards;
                  const isSelected = t.id === activeTeamId;
                  return (
                    <tr key={t.id} className={isSelected ? "bg-slate-50" : undefined}>
                      <td className="py-2 pr-3 font-mono font-semibold">{t.team_code}</td>
                      <td className="py-2 pr-3">{t.team_name}</td>
                      <td className="py-2 pr-3">{ward ? `${ward.ward_code} — ${ward.ward_name_en}` : t.ward_id}</td>
                      <td className="py-2 pr-3">
                        <Badge>{t.is_active ? "Active" : "Inactive"}</Badge>
                      </td>
                      <td className="py-2">
                        <Button
                          variant={isSelected ? "primary" : "secondary"}
                          className="px-2.5 py-1 text-xs"
                          onClick={() => setSelectedTeamId(t.id)}
                        >
                          {isSelected ? "Managing Roster" : "Manage Members"}
                        </Button>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </DataState>
        </CardContent>
      </Card>

      {selectedTeam && (
        <Card>
          <CardHeader className="flex flex-wrap items-center justify-between gap-2">
            <div>
              <CardTitle>
                Team Roster — {selectedTeam.team_code} ({selectedTeam.team_name})
              </CardTitle>
              <p className="mt-0.5 text-xs text-slate-500">
                Assign active sanitation workers or a supervisor to this team. Workers see tasks assigned to their team or directly to their account.
              </p>
            </div>
            <Badge className="bg-slate-100 text-slate-800">
              {(membersQuery.data ?? []).length} Active Member(s)
            </Badge>
          </CardHeader>
          <CardContent className="space-y-4">
            <div className="grid gap-3 rounded-lg border border-slate-200 bg-slate-50 p-3 sm:grid-cols-4">
              <div className="sm:col-span-2">
                <Select
                  aria-label="Staff member"
                  value={memberUserId}
                  onChange={(e) => setMemberUserId(e.target.value)}
                >
                  <option value="">Select active staff or supervisor...</option>
                  {(fieldStaffQuery.data ?? []).map((staff) => (
                    <option key={staff.user_id} value={staff.user_id}>
                      {formatStaffLabel(staff)}
                      {activeMemberIds.has(staff.user_id) ? " [In team]" : ""}
                    </option>
                  ))}
                </Select>
              </div>
              <Select
                aria-label="Team member role"
                value={memberRole}
                onChange={(e) =>
                  setMemberRole(e.target.value as "sanitation_worker" | "supervisor")
                }
              >
                <option value="sanitation_worker">Sanitation Worker</option>
                <option value="supervisor">Supervisor</option>
              </Select>
              <Button
                disabled={!memberUserId || memberMutation.isPending}
                onClick={() =>
                  memberMutation.mutate({
                    userId: memberUserId,
                    role: memberRole,
                    action: "add",
                  })
                }
              >
                Add Member
              </Button>
            </div>

            {fieldStaffQuery.error && (
              <Alert variant="warning">
                Could not load eligible staff roster:{" "}
                {fieldStaffQuery.error instanceof Error
                  ? fieldStaffQuery.error.message
                  : "Unknown error"}
              </Alert>
            )}

            <DataState
              isLoading={membersQuery.isLoading}
              error={membersQuery.error}
              isEmpty={(membersQuery.data ?? []).length === 0}
              emptyTitle="No active members assigned to this team yet"
            >
              <table className="w-full text-left text-xs">
                <thead className="border-b border-slate-200 text-slate-500">
                  <tr>
                    <th className="py-2 pr-3">Name</th>
                    <th className="py-2 pr-3">Email / Emp ID</th>
                    <th className="py-2 pr-3">Team Role</th>
                    <th className="py-2 pr-3">Joined</th>
                    <th className="py-2">Action</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-slate-100">
                  {(membersQuery.data ?? []).map((m) => (
                    <tr key={m.id}>
                      <td className="py-2 pr-3 font-medium">
                        {m.profiles?.full_name ?? m.user_id}
                      </td>
                      <td className="py-2 pr-3 font-mono">
                        {m.profiles?.email ?? "—"}
                        {m.profiles?.employee_id ? ` · ${m.profiles.employee_id}` : ""}
                      </td>
                      <td className="py-2 pr-3">
                        <Badge className="bg-emerald-50 text-emerald-800">
                          {ROLE_LABELS[m.member_role] ?? m.member_role}
                        </Badge>
                      </td>
                      <td className="py-2 pr-3">{formatDateTime(m.joined_at)}</td>
                      <td className="py-2">
                        <Button
                          variant="danger"
                          className="px-2.5 py-1 text-xs"
                          disabled={memberMutation.isPending}
                          onClick={() =>
                            memberMutation.mutate({
                              userId: m.user_id,
                              role: m.member_role,
                              action: "remove",
                            })
                          }
                        >
                          Remove
                        </Button>
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </DataState>
          </CardContent>
        </Card>
      )}
    </div>
  );
}

export function AssignmentsPage() {
  const qc = useQueryClient();
  const verifiedQuery = useWasteReports({ status: "verified" });
  const teamsQuery = useSanitationTeams();
  const fieldStaffQuery = useFieldStaffRoster();

  const [selectedIds, setSelectedIds] = useState<string[]>([]);
  const [targetTeamId, setTargetTeamId] = useState("");
  const [targetWorkerId, setTargetWorkerId] = useState("");
  const [instructions, setInstructions] = useState("");
  const [batchSummary, setBatchSummary] = useState<{
    succeeded: number;
    failed: number;
    results: Array<{ reportId: string; ok: boolean; message?: string }>;
  } | null>(null);

  const assignMutation = useMutation({
    mutationFn: async () => {
      const items = (verifiedQuery.data ?? [])
        .filter((r) => selectedIds.includes(r.id))
        .map((r) => ({
          reportId: r.id,
          expectedReportVersion: r.version,
          teamId: targetTeamId || undefined,
          assignedWorkerId: targetWorkerId || undefined,
          instructions: instructions.trim() || undefined,
        }));
      return invokeEdgeFunction<{
        succeeded: number;
        failed: number;
        results: Array<{ reportId: string; ok: boolean; message?: string }>;
      }>("assign-complaint", { items });
    },
    onSuccess: (res) => {
      setBatchSummary(res);
      setSelectedIds([]);
      void qc.invalidateQueries({ queryKey: ["waste-reports"] });
    },
  });

  const toggleId = (id: string) => {
    setSelectedIds((prev) =>
      prev.includes(id) ? prev.filter((x) => x !== id) : [...prev, id]
    );
  };

  return (
    <div className="space-y-5">
      <div>
        <h1 className="text-xl font-semibold text-slate-900">Assignment Management</h1>
        <p className="text-xs text-slate-500">
          Dispatch verified complaints to sanitation teams and/or specific workers with optimistic locking and explicit bulk partial-failure reporting.
        </p>
      </div>

      {batchSummary && (
        <Alert variant={batchSummary.failed > 0 ? "warning" : "success"}>
          Assigned {batchSummary.succeeded} report(s); failed {batchSummary.failed} report(s).
          {batchSummary.results
            .filter((r) => !r.ok)
            .map((r) => (
              <p key={r.reportId} className="mt-1 font-mono text-xs">
                {r.reportId}: {r.message}
              </p>
            ))}
        </Alert>
      )}

      {assignMutation.error && (
        <Alert variant="error">
          {assignMutation.error instanceof Error ? assignMutation.error.message : "Assignment error"}
        </Alert>
      )}

      <Card>
        <CardContent className="grid gap-3 p-4 md:grid-cols-4">
          <Select aria-label="Target sanitation team" value={targetTeamId} onChange={(e) => setTargetTeamId(e.target.value)}>
            <option value="">Select sanitation team...</option>
            {(teamsQuery.data ?? []).map((t) => (
              <option key={t.id} value={t.id}>
                {t.team_code} — {t.team_name}
              </option>
            ))}
          </Select>
          <Select
            aria-label="Assigned worker"
            value={targetWorkerId}
            onChange={(e) => setTargetWorkerId(e.target.value)}
          >
            <option value="">Optional: Direct worker...</option>
            {(fieldStaffQuery.data ?? []).map((w) => (
              <option key={w.user_id} value={w.user_id}>
                {formatStaffLabel(w)}
              </option>
            ))}
          </Select>
          <Input
            placeholder="Dispatch instructions (optional)"
            value={instructions}
            onChange={(e) => setInstructions(e.target.value)}
          />
          <Button
            disabled={
              selectedIds.length === 0 ||
              (!targetTeamId && !targetWorkerId) ||
              assignMutation.isPending
            }
            onClick={() => assignMutation.mutate()}
          >
            Assign {selectedIds.length} Selected Report(s)
          </Button>
        </CardContent>
      </Card>

      <Card>
        <CardContent>
          <DataState
            isLoading={verifiedQuery.isLoading}
            error={verifiedQuery.error}
            isEmpty={(verifiedQuery.data?.length ?? 0) === 0}
            emptyTitle="No verified complaints pending assignment"
          >
            <table className="w-full text-left text-xs">
              <thead className="border-b border-slate-200 text-slate-500">
                <tr>
                  <th className="py-2 pr-3">Select</th>
                  <th className="py-2 pr-3">Tracking #</th>
                  <th className="py-2 pr-3">Ward</th>
                  <th className="py-2 pr-3">Status</th>
                  <th className="py-2">Version</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100 tabular-nums">
                {(verifiedQuery.data ?? []).map((r) => (
                  <tr key={r.id}>
                    <td className="py-2 pr-3">
                      <input
                        type="checkbox"
                        aria-label={`Select ${r.tracking_number}`}
                        checked={selectedIds.includes(r.id)}
                        onChange={() => toggleId(r.id)}
                      />
                    </td>
                    <td className="py-2 pr-3 font-mono font-semibold">{r.tracking_number}</td>
                    <td className="py-2 pr-3">{r.wards?.ward_code ?? "Unassigned"}</td>
                    <td className="py-2 pr-3">
                      <Badge className={STATUS_BADGE_CLASSES[r.status]}>
                        {STATUS_LABELS[r.status]}
                      </Badge>
                    </td>
                    <td className="py-2">v{r.version}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </DataState>
        </CardContent>
      </Card>
    </div>
  );
}
