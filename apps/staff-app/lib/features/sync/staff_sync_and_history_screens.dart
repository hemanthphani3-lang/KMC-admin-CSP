import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers.dart';
import '../../data/local/staff_database.dart';
import '../sync/staff_sync_engine.dart';

class PendingSyncScreen extends ConsumerStatefulWidget {
  const PendingSyncScreen({super.key});

  @override
  ConsumerState<PendingSyncScreen> createState() => _PendingSyncScreenState();
}

class _PendingSyncScreenState extends ConsumerState<PendingSyncScreen> {
  List<PendingAction> _actions = [];
  List<PendingMediaUpload> _media = [];
  bool _syncing = false;
  String? _summaryText;

  @override
  void initState() {
    super.initState();
    _loadQueues();
  }

  Future<void> _loadQueues() async {
    final userId = ref.read(staffAuthProvider).session?.userId;
    if (userId == null) return;
    final db = ref.read(staffDatabaseProvider);
    final acts = await db.getAllPendingActionsForUser(userId);
    final meds = await db.getAllUnsyncedMediaForUser(userId);
    if (mounted) {
      setState(() {
        _actions = acts;
        _media = meds;
      });
    }
  }

  Future<void> _syncNow() async {
    final userId = ref.read(staffAuthProvider).session?.userId;
    if (userId == null) return;
    setState(() {
      _syncing = true;
      _summaryText = null;
    });
    final engine = StaffSyncEngine(
      ref.read(staffDatabaseProvider),
      ref.read(staffApiProvider),
    );
    final res = await engine.syncAll(userId, forceIgnoreBackoff: true);
    await _loadQueues();
    if (mounted) {
      setState(() {
        _syncing = false;
        _summaryText =
            'Synced: ${res.syncedCount}, Stale Rejected: ${res.rejectedStaleCount}, Conflicts: ${res.conflictCount}, Retrying: ${res.transientFailureCount}'
            '${res.messages.isNotEmpty ? '\n${res.messages.join('\n')}' : ''}';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(staffStringsProvider);
    return Scaffold(
      appBar: AppBar(title: Text(s.pendingSync)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: _syncing ? null : _syncNow,
            icon: const Icon(Icons.sync),
            label: Text(_syncing ? 'Synchronizing...' : s.syncNow),
          ),
          if (_summaryText != null) ...[
            const SizedBox(height: 12),
            Card(
              color: Colors.amber.shade50,
              child: Padding(padding: const EdgeInsets.all(12), child: Text(_summaryText!)),
            ),
          ],
          const SizedBox(height: 16),
          const Text('Media Upload Queue', style: TextStyle(fontWeight: FontWeight.w700)),
          if (_media.isEmpty)
            const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('No pending evidence uploads.')),
          ..._media.map(
            (m) => Card(
              child: ListTile(
                title: Text('${m.evidencePhase.toUpperCase()} (${(m.byteSize / 1024).toStringAsFixed(0)} KB)'),
                subtitle: Text('State: ${m.uploadState} · Retries: ${m.retryCount}\n${m.lastError ?? ''}'),
              ),
            ),
          ),
          const SizedBox(height: 16),
          const Text('Action Mutation Queue', style: TextStyle(fontWeight: FontWeight.w700)),
          if (_actions.isEmpty)
            const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('No queued task actions.')),
          ..._actions.map(
            (a) => Card(
              child: ListTile(
                title: Text(a.operationType),
                subtitle: Text(
                  'State: ${a.syncState} · Retries: ${a.retryCount}\n${a.lastError ?? ''}',
                ),
                trailing: a.syncState == 'rejected_stale'
                    ? const Icon(Icons.warning_amber, color: Colors.red)
                    : a.syncState == 'synced'
                        ? const Icon(Icons.check_circle, color: Colors.green)
                        : const Icon(Icons.schedule),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class VerificationStatusScreen extends ConsumerWidget {
  const VerificationStatusScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(staffStringsProvider);
    return Scaffold(
      appBar: AppBar(title: Text(s.verificationStatus)),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: ref.read(staffApiProvider).fetchCleanupVerifications(),
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(child: Padding(padding: const EdgeInsets.all(16), child: Text('${snap.error}')));
          }
          final rows = snap.data ?? [];
          if (rows.isEmpty) {
            return const Center(child: Text('No cleanup verification submissions yet.'));
          }
          return ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: rows.length,
            itemBuilder: (ctx, i) {
              final r = rows[i];
              final tracking = ((r['waste_reports'] as Map<String, dynamic>?)?['tracking_number']) ?? r['report_id'];
              return Card(
                child: ListTile(
                  title: Text('$tracking — ${r['decision']}'.toUpperCase()),
                  subtitle: Text('${r['decision_reason'] ?? 'Pending supervisor inspection'}\nSubmitted: ${r['submitted_at']}'),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class TaskHistoryScreen extends ConsumerWidget {
  const TaskHistoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(staffStringsProvider);
    return Scaffold(
      appBar: AppBar(title: Text(s.taskHistory)),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: ref.read(staffApiProvider).fetchAssignmentHistory(),
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(child: Padding(padding: const EdgeInsets.all(16), child: Text('${snap.error}')));
          }
          final rows = snap.data ?? [];
          if (rows.isEmpty) {
            return const Center(child: Text('No historical task assignments.'));
          }
          return ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: rows.length,
            itemBuilder: (ctx, i) {
              final r = rows[i];
              final tracking = ((r['waste_reports'] as Map<String, dynamic>?)?['tracking_number']) ?? r['report_id'];
              return Card(
                child: ListTile(
                  title: Text('$tracking — ${s.statusLabel(r['status'] as String)}'),
                  subtitle: Text(r['revoked_reason'] as String? ?? 'Updated: ${r['updated_at']}'),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class StaffNotificationsScreen extends ConsumerWidget {
  const StaffNotificationsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(staffStringsProvider);
    return Scaffold(
      appBar: AppBar(title: Text(s.notifications)),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: ref.read(staffApiProvider).fetchNotifications(),
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(child: Text('${snap.error}'));
          }
          final rows = snap.data ?? [];
          if (rows.isEmpty) {
            return const Center(child: Text('No staff notifications.'));
          }
          return ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: rows.length,
            itemBuilder: (ctx, i) {
              final n = rows[i];
              return Card(
                child: ListTile(
                  title: Text('${s.isTelugu ? (n['title_te'] ?? n['title_en']) : n['title_en']}'),
                  subtitle: Text('${s.isTelugu ? (n['body_te'] ?? n['body_en']) : n['body_en']}'),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class StaffProfileScreen extends ConsumerWidget {
  const StaffProfileScreen({super.key});

  Future<void> _confirmLogoutWithPendingCheck(BuildContext context, WidgetRef ref) async {
    final userId = ref.read(staffAuthProvider).session?.userId;
    final s = ref.read(staffStringsProvider);
    int pending = 0;
    if (userId != null) {
      pending = await ref.read(staffDatabaseProvider).countUnsyncedOperationsForUser(userId);
    }
    if (!context.mounted) return;

    if (pending > 0) {
      final proceed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Pending Offline Work'),
          content: Text('$pending unsynced item(s) exist.\n${s.logoutPendingWarning}'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Stay & Sync'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Sign Out Anyway'),
            ),
          ],
        ),
      );
      if (proceed != true) return;
    }
    await ref.read(staffAuthProvider.notifier).signOut();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(staffStringsProvider);
    final auth = ref.watch(staffAuthProvider);

    return Scaffold(
      appBar: AppBar(title: Text(s.profile)),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          ListTile(
            title: Text(auth.fullName ?? 'Municipal Staff'),
            subtitle: Text('${auth.session?.email ?? ''}\nRole: ${auth.role ?? 'staff'} · Emp ID: ${auth.employeeId ?? '—'}'),
            isThreeLine: true,
          ),
          const Divider(),
          SwitchListTile(
            title: const Text('Telugu Language (తెలుగు)'),
            value: s.isTelugu,
            onChanged: (te) {
              ref.read(staffLocaleProvider.notifier).state =
                  te ? const Locale('te') : const Locale('en');
            },
          ),
          const SizedBox(height: 24),
          FilledButton.tonal(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: () => _confirmLogoutWithPendingCheck(context, ref),
            child: const Text('Sign Out'),
          ),
        ],
      ),
    );
  }
}
