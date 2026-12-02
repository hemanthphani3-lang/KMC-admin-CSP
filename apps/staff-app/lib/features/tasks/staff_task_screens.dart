import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/network/staff_api_client.dart';
import '../../core/providers.dart';
import '../../data/local/staff_database.dart';
import '../sync/staff_sync_engine.dart';

Future<void> _openExternalDirections(
  BuildContext context,
  double? lat,
  double? lng,
  String label,
) async {
  if (lat == null || lng == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('No GPS coordinates available for this task yet.')),
    );
    return;
  }
  final encodedLabel = Uri.encodeComponent(label);
  final geoUri = Uri.parse('geo:$lat,$lng?q=$lat,$lng($encodedLabel)');
  if (await canLaunchUrl(geoUri)) {
    await launchUrl(geoUri, mode: LaunchMode.externalApplication);
    return;
  }
  final webUri = Uri.parse('https://www.google.com/maps/search/?api=1&query=$lat,$lng');
  if (await canLaunchUrl(webUri)) {
    await launchUrl(webUri, mode: LaunchMode.externalApplication);
    return;
  }
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Coordinates: ${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)}')),
    );
  }
}

class AssignedTasksScreen extends ConsumerStatefulWidget {
  const AssignedTasksScreen({super.key});

  @override
  ConsumerState<AssignedTasksScreen> createState() => _AssignedTasksScreenState();
}

class _AssignedTasksScreenState extends ConsumerState<AssignedTasksScreen> {
  List<CachedAssignment> _tasks = [];
  List<PendingAction> _pendingActions = [];
  List<PendingMediaUpload> _pendingMedia = [];
  int _pendingCount = 0;
  bool _loading = true;
  bool _syncing = false;
  int _tabIndex = 0;
  String? _bannerMsg;
  String? _syncSummary;
  String? _selectedWardFilter;

  @override
  void initState() {
    super.initState();
    _loadTasks(fetchRemote: true);
  }

  Future<void> _loadTasks({bool fetchRemote = false}) async {
    final userId = ref.read(staffAuthProvider).session?.userId;
    if (userId == null) return;
    final db = ref.read(staffDatabaseProvider);
    final api = ref.read(staffApiProvider);
    final engine = StaffSyncEngine(db, api);

    if (fetchRemote) {
      try {
        await engine.refreshTasksFromServer(userId);
        if (mounted) setState(() => _bannerMsg = null);
      } on StaffApiError catch (e) {
        if (mounted) setState(() => _bannerMsg = '${e.message} (Showing offline cache)');
      }
    }

    final cached = await db.getAssignmentsForUser(userId);
    final pending = await db.countUnsyncedOperationsForUser(userId);
    final acts = await db.getAllPendingActionsForUser(userId);
    final meds = await db.getAllUnsyncedMediaForUser(userId);
    if (mounted) {
      setState(() {
        _tasks = cached;
        _pendingCount = pending;
        _pendingActions = acts;
        _pendingMedia = meds;
        _loading = false;
      });
    }
  }

  Future<void> _runSyncNow() async {
    final userId = ref.read(staffAuthProvider).session?.userId;
    if (userId == null) return;
    setState(() {
      _syncing = true;
      _syncSummary = null;
    });
    final engine = StaffSyncEngine(
      ref.read(staffDatabaseProvider),
      ref.read(staffApiProvider),
    );
    final res = await engine.syncAll(userId, forceIgnoreBackoff: true);
    await _loadTasks(fetchRemote: true);
    if (mounted) {
      setState(() {
        _syncing = false;
        _syncSummary =
            'Synced: ${res.syncedCount} · Rejected: ${res.rejectedStaleCount} · Conflicts: ${res.conflictCount} · Retrying: ${res.transientFailureCount}';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(staffStringsProvider);
    final auth = ref.watch(staffAuthProvider);
    final isTestBinding = WidgetsBinding.instance.runtimeType.toString().contains('Test');
    final inProgressCount = _tasks
        .where((t) => t.assignmentStatus == 'in_progress' || t.assignmentStatus == 'rework_required')
        .length;

    return Scaffold(
      appBar: _tabIndex == 0
          ? null
          : AppBar(
              title: Text(
                switch (_tabIndex) {
                  1 => 'Assigned Locations Map',
                  2 => s.pendingSync,
                  _ => s.profile,
                },
              ),
              actions: [
                IconButton(
                  tooltip: 'Refresh',
                  icon: const Icon(Icons.refresh),
                  onPressed: () => _loadTasks(fetchRemote: true),
                ),
                IconButton(
                  tooltip: s.notifications,
                  icon: const Icon(Icons.notifications_outlined),
                  onPressed: () => context.push('/notifications'),
                ),
              ],
            ),
      body: switch (_tabIndex) {
        1 => _StaffLocationsMapTab(
            tasks: _tasks,
            isTestBinding: isTestBinding,
            onRefresh: () => _loadTasks(fetchRemote: true),
            onOpenTask: (t) => context.push('/task-details', extra: t).then((_) => _loadTasks()),
          ),
        2 => _StaffSyncTab(
            pendingActions: _pendingActions,
            pendingMedia: _pendingMedia,
            syncing: _syncing,
            summaryText: _syncSummary,
            onSyncNow: _runSyncNow,
            onOpenFullSync: () => context.push('/pending-sync').then((_) => _loadTasks()),
          ),
        3 => _StaffAccountTab(
            auth: auth,
            s: s,
            pendingCount: _pendingCount,
            onOpenVerificationStatus: () => context.push('/verification-status'),
            onOpenHistory: () => context.push('/history'),
            onOpenNotifications: () => context.push('/notifications'),
            onOpenProfile: () => context.push('/profile'),
            onToggleLanguage: () {
              final cur = ref.read(staffLocaleProvider);
              ref.read(staffLocaleProvider.notifier).state =
                  cur.languageCode == 'en' ? const Locale('te') : const Locale('en');
            },
          ),
        _ => RefreshIndicator(
            onRefresh: () => _loadTasks(fetchRemote: true),
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : ListView(
                    padding: EdgeInsets.zero,
                    children: [
                      Container(
                        decoration: const BoxDecoration(
                          color: Color(0xFF0F2D52),
                          borderRadius: BorderRadius.vertical(bottom: Radius.circular(24)),
                        ),
                        child: SafeArea(
                          bottom: false,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    if (!isTestBinding) ...[
                                      ClipRRect(
                                        borderRadius: BorderRadius.circular(10),
                                        child: Image.asset(
                                          'assets/branding/staff-app-logo.jpg',
                                          width: 42,
                                          height: 42,
                                          fit: BoxFit.cover,
                                          semanticLabel: 'Klean Kakinada Staff logo',
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                    ],
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            s.appTitle,
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 18,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                          Text(
                                            '${auth.fullName ?? 'Field Staff'} · ${auth.employeeId ?? 'STAFF'}',
                                            style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 11),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ],
                                      ),
                                    ),
                                    InkWell(
                                      borderRadius: BorderRadius.circular(16),
                                      onTap: () => setState(() => _tabIndex = 2),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                        decoration: BoxDecoration(
                                          color: Colors.white.withValues(alpha: 0.14),
                                          borderRadius: BorderRadius.circular(16),
                                          border: Border.all(color: Colors.white24),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Icon(Icons.sync, color: Color(0xFFFCD34D), size: 15),
                                            const SizedBox(width: 4),
                                            Text(
                                              '$_pendingCount',
                                              style: const TextStyle(
                                                color: Color(0xFFFCD34D),
                                                fontSize: 12,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: s.notifications,
                                      icon: const Icon(Icons.notifications_outlined, color: Colors.white),
                                      onPressed: () => context.push('/notifications'),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 14),
                                Row(
                                  children: [
                                    Expanded(
                                      child: _HeaderStatChip(
                                        label: 'Assigned',
                                        value: '${_tasks.length}',
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: _HeaderStatChip(
                                        label: 'Active / Rework',
                                        value: '$inProgressCount',
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: _HeaderStatChip(
                                        label: 'Sync Queue',
                                        value: '$_pendingCount',
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (auth.status == StaffAuthStatus.suspended)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: Card(
                                  color: Colors.red.shade50,
                                  child: Padding(
                                    padding: const EdgeInsets.all(12),
                                    child: Text(
                                      auth.errorMessage ?? 'Staff account suspended.',
                                      style: TextStyle(color: Colors.red.shade900),
                                    ),
                                  ),
                                ),
                              ),
                            if (_bannerMsg != null)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: Card(
                                  color: const Color(0xFFFFFBEB),
                                  child: Container(
                                    decoration: const BoxDecoration(
                                      border: Border(
                                        left: BorderSide(color: Color(0xFFC26D10), width: 4),
                                      ),
                                    ),
                                    padding: const EdgeInsets.all(12),
                                    child: Text(
                                      _bannerMsg!,
                                      style: const TextStyle(color: Color(0xFF92400E), fontSize: 12),
                                    ),
                                  ),
                                ),
                              ),
                            Row(
                              children: [
                                Expanded(
                                  child: OutlinedButton.icon(
                                    onPressed: () => setState(() => _tabIndex = 1),
                                    icon: const Icon(Icons.map_outlined, size: 17),
                                    label: const Text('Site Map'),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: OutlinedButton.icon(
                                    onPressed: () => context.push('/verification-status'),
                                    icon: const Icon(Icons.verified_outlined, size: 17),
                                    label: Text(s.verificationStatus),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            Builder(
                              builder: (context) {
                                final distinctWards = _tasks
                                    .map((t) => t.wardLabel?.trim())
                                    .whereType<String>()
                                    .where((w) => w.isNotEmpty)
                                    .toSet()
                                    .toList()
                                  ..sort();
                                final activeWardFilter =
                                    distinctWards.contains(_selectedWardFilter)
                                        ? _selectedWardFilter
                                        : null;
                                final visibleTasks = activeWardFilter == null
                                    ? _tasks
                                    : _tasks
                                        .where((t) => t.wardLabel?.trim() == activeWardFilter)
                                        .toList();

                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    if (distinctWards.isNotEmpty) ...[
                                      SingleChildScrollView(
                                        scrollDirection: Axis.horizontal,
                                        child: Row(
                                          children: [
                                            Padding(
                                              padding: const EdgeInsets.only(right: 8),
                                              child: ChoiceChip(
                                                label: Text('All Wards (${_tasks.length})'),
                                                selected: activeWardFilter == null,
                                                onSelected: (_) =>
                                                    setState(() => _selectedWardFilter = null),
                                              ),
                                            ),
                                            ...distinctWards.map(
                                              (wardName) => Padding(
                                                padding: const EdgeInsets.only(right: 8),
                                                child: ChoiceChip(
                                                  label: Text(wardName),
                                                  selected: activeWardFilter == wardName,
                                                  onSelected: (_) => setState(
                                                    () => _selectedWardFilter =
                                                        activeWardFilter == wardName ? null : wardName,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(height: 12),
                                    ],
                                    if (visibleTasks.isEmpty)
                                      Card(
                                        child: Padding(
                                          padding: const EdgeInsets.all(24),
                                          child: Column(
                                            children: [
                                              Container(
                                                padding: const EdgeInsets.all(14),
                                                decoration: const BoxDecoration(
                                                  color: Color(0xFFEEF4FA),
                                                  shape: BoxShape.circle,
                                                ),
                                                child: const Icon(
                                                  Icons.location_searching,
                                                  size: 32,
                                                  color: Color(0xFF0F2D52),
                                                ),
                                              ),
                                              const SizedBox(height: 12),
                                              const Text(
                                                'No active assignments in queue',
                                                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                                              ),
                                              const SizedBox(height: 6),
                                              const Text(
                                                'Assigned cleanup sites, GPS coordinates, and ward landmarks from your supervisor will appear here and on the Locations Map tab.',
                                                textAlign: TextAlign.center,
                                                style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                                              ),
                                              const SizedBox(height: 14),
                                              FilledButton.icon(
                                                onPressed: () => _loadTasks(fetchRemote: true),
                                                icon: const Icon(Icons.refresh, size: 18),
                                                label: const Text('Refresh Queue'),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ...visibleTasks.map(
                                      (t) => Padding(
                                        padding: const EdgeInsets.only(bottom: 12),
                                        child: _StaffTaskCard(
                                          task: t,
                                          statusText: s.statusLabel(t.assignmentStatus),
                                          onOpenDetails: () => context
                                              .push('/task-details', extra: t)
                                              .then((_) => _loadTasks()),
                                          onOpenMap: () => context.push('/task-map', extra: t),
                                          onNavigate: () => _openExternalDirections(
                                            context,
                                            t.targetLat,
                                            t.targetLng,
                                            t.trackingNumber,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
          ),
      },
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        backgroundColor: Colors.white,
        indicatorColor: const Color(0xFFD5E2F1),
        onDestinationSelected: (idx) => setState(() => _tabIndex = idx),
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.assignment_outlined),
            selectedIcon: const Icon(Icons.assignment, color: Color(0xFF0F2D52)),
            label: s.assignedTasks,
          ),
          const NavigationDestination(
            icon: Icon(Icons.map_outlined),
            selectedIcon: Icon(Icons.map, color: Color(0xFF0F2D52)),
            label: 'Locations',
          ),
          NavigationDestination(
            icon: Badge.count(
              count: _pendingCount,
              isLabelVisible: _pendingCount > 0,
              child: const Icon(Icons.sync_outlined),
            ),
            selectedIcon: const Icon(Icons.sync, color: Color(0xFF0F2D52)),
            label: 'Sync',
          ),
          const NavigationDestination(
            icon: Icon(Icons.person_outline),
            selectedIcon: Icon(Icons.person, color: Color(0xFF0F2D52)),
            label: 'Account',
          ),
        ],
      ),
    );
  }
}

class _HeaderStatChip extends StatelessWidget {
  const _HeaderStatChip({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800),
          ),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 10),
          ),
        ],
      ),
    );
  }
}

class _StaffTaskCard extends StatelessWidget {
  const _StaffTaskCard({
    required this.task,
    required this.statusText,
    required this.onOpenDetails,
    required this.onOpenMap,
    required this.onNavigate,
  });

  final CachedAssignment task;
  final String statusText;
  final VoidCallback onOpenDetails;
  final VoidCallback onOpenMap;
  final VoidCallback onNavigate;

  @override
  Widget build(BuildContext context) {
    final hasCoords = task.targetLat != null && task.targetLng != null;
    final coordLabel = hasCoords
        ? '${task.targetLat!.toStringAsFixed(5)}, ${task.targetLng!.toStringAsFixed(5)}'
        : 'Coordinates pending';

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    task.trackingNumber,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0F2D52),
                    ),
                  ),
                ),
                if (task.reworkCount > 0)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFEF2F2),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        'REWORK #${task.reworkCount}',
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF991B1B),
                        ),
                      ),
                    ),
                  ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEEF4FA),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    task.priority.toUpperCase(),
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF0F2D52),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '${task.categoryName ?? 'Sanitation Task'} · $statusText',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
            ),
            if ((task.description ?? '').isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(task.description!, style: const TextStyle(fontSize: 12, color: Color(0xFF334155))),
            ],
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.location_on_outlined, size: 16, color: Color(0xFF0F2D52)),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          task.wardLabel != null
                              ? 'Ward: ${task.wardLabel} (Provisional unless KMC confirmed)'
                              : 'Ward: Pending official boundary classification',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'Landmark: ${task.landmarkText ?? 'Not specified'} · GPS: $coordLabel',
                    style: const TextStyle(fontSize: 11, color: Color(0xFF475569)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: onOpenMap,
                    icon: const Icon(Icons.map_outlined, size: 16),
                    label: const Text('Map'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: hasCoords ? onNavigate : null,
                    icon: const Icon(Icons.directions_outlined, size: 16),
                    label: const Text('Navigate'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton(
                    onPressed: onOpenDetails,
                    child: const Text('Open'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _StaffLocationsMapTab extends StatelessWidget {
  const _StaffLocationsMapTab({
    required this.tasks,
    required this.isTestBinding,
    required this.onRefresh,
    required this.onOpenTask,
  });

  final List<CachedAssignment> tasks;
  final bool isTestBinding;
  final VoidCallback onRefresh;
  final ValueChanged<CachedAssignment> onOpenTask;

  @override
  Widget build(BuildContext context) {
    final geolocated = tasks.where((t) => t.targetLat != null && t.targetLng != null).toList();
    final center = geolocated.isNotEmpty
        ? LatLng(geolocated.first.targetLat!, geolocated.first.targetLng!)
        : const LatLng(16.9891, 82.2475);

    return RefreshIndicator(
      onRefresh: () async => onRefresh(),
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: 270,
                  child: FlutterMap(
                    options: MapOptions(
                      initialCenter: center,
                      initialZoom: geolocated.isNotEmpty ? 14.0 : 12.8,
                    ),
                    children: [
                      if (!isTestBinding)
                        TileLayer(
                          urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                          userAgentPackageName: 'org.kmc.cleancity.staff',
                        ),
                      MarkerLayer(
                        markers: geolocated
                            .map(
                              (t) => Marker(
                                point: LatLng(t.targetLat!, t.targetLng!),
                                width: 42,
                                height: 42,
                                child: GestureDetector(
                                  onTap: () => onOpenTask(t),
                                  child: const Icon(
                                    Icons.location_on,
                                    color: Color(0xFFB91C1C),
                                    size: 38,
                                  ),
                                ),
                              ),
                            )
                            .toList(),
                      ),
                    ],
                  ),
                ),
                Container(
                  color: const Color(0xFFF8FAFC),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: Text(
                    '${geolocated.length} geolocated assignment site(s) in Kakinada',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF0F2D52)),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (tasks.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Center(
                  child: Text(
                    'No assigned site locations to display yet.',
                    style: TextStyle(color: Color(0xFF64748B)),
                  ),
                ),
              ),
            ),
          ...tasks.map(
            (t) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Card(
                child: ListTile(
                  leading: const CircleAvatar(
                    backgroundColor: Color(0xFFEEF4FA),
                    child: Icon(Icons.pin_drop, color: Color(0xFF0F2D52)),
                  ),
                  title: Text(t.trackingNumber, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(
                    '${t.wardLabel ?? 'Ward pending'} · ${t.landmarkText ?? 'No landmark'}\n'
                    '${t.targetLat != null ? '${t.targetLat!.toStringAsFixed(5)}, ${t.targetLng!.toStringAsFixed(5)}' : 'No GPS coordinates'}',
                  ),
                  isThreeLine: true,
                  trailing: IconButton(
                    tooltip: 'Navigate',
                    icon: const Icon(Icons.directions, color: Color(0xFF0F2D52)),
                    onPressed: () =>
                        _openExternalDirections(context, t.targetLat, t.targetLng, t.trackingNumber),
                  ),
                  onTap: () => onOpenTask(t),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StaffSyncTab extends StatelessWidget {
  const _StaffSyncTab({
    required this.pendingActions,
    required this.pendingMedia,
    required this.syncing,
    required this.summaryText,
    required this.onSyncNow,
    required this.onOpenFullSync,
  });

  final List<PendingAction> pendingActions;
  final List<PendingMediaUpload> pendingMedia;
  final bool syncing;
  final String? summaryText;
  final VoidCallback onSyncNow;
  final VoidCallback onOpenFullSync;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        FilledButton.icon(
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          onPressed: syncing ? null : onSyncNow,
          icon: const Icon(Icons.sync),
          label: Text(syncing ? 'Synchronizing...' : 'Sync All Pending Work'),
        ),
        if (summaryText != null) ...[
          const SizedBox(height: 12),
          Card(
            color: const Color(0xFFFFFBEB),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(summaryText!, style: const TextStyle(fontSize: 12)),
            ),
          ),
        ],
        const SizedBox(height: 14),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Queued Evidence Photos: ${pendingMedia.length}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Text(
                  'Queued Task Mutations: ${pendingActions.length}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                  onPressed: onOpenFullSync,
                  child: const Text('Inspect Detailed Retry Queue'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _StaffAccountTab extends StatelessWidget {
  const _StaffAccountTab({
    required this.auth,
    required this.s,
    required this.pendingCount,
    required this.onOpenVerificationStatus,
    required this.onOpenHistory,
    required this.onOpenNotifications,
    required this.onOpenProfile,
    required this.onToggleLanguage,
  });

  final StaffAuthState auth;
  final dynamic s;
  final int pendingCount;
  final VoidCallback onOpenVerificationStatus;
  final VoidCallback onOpenHistory;
  final VoidCallback onOpenNotifications;
  final VoidCallback onOpenProfile;
  final VoidCallback onToggleLanguage;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: ListTile(
            leading: const CircleAvatar(
              backgroundColor: Color(0xFF0F2D52),
              child: Icon(Icons.engineering, color: Colors.white),
            ),
            title: Text(auth.fullName ?? 'Field Staff', style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(
              '${auth.session?.email ?? ''}\nRole: ${auth.role ?? 'staff'} · Emp ID: ${auth.employeeId ?? '—'}',
            ),
            isThreeLine: true,
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.verified_outlined),
                title: Text(s.verificationStatus as String),
                trailing: const Icon(Icons.chevron_right),
                onTap: onOpenVerificationStatus,
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.history),
                title: Text(s.taskHistory as String),
                trailing: const Icon(Icons.chevron_right),
                onTap: onOpenHistory,
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.notifications_outlined),
                title: Text(s.notifications as String),
                trailing: const Icon(Icons.chevron_right),
                onTap: onOpenNotifications,
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.translate),
                title: Text((s.isTelugu as bool) ? 'Switch to English' : 'తెలుగులోకి మార్చండి'),
                trailing: const Icon(Icons.swap_horiz),
                onTap: onToggleLanguage,
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.logout, color: Color(0xFFB91C1C)),
                title: Text(
                  pendingCount > 0 ? 'Profile & Sign Out ($pendingCount pending sync)' : 'Profile & Sign Out',
                  style: const TextStyle(color: Color(0xFFB91C1C), fontWeight: FontWeight.w600),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: onOpenProfile,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class TaskDetailsScreen extends ConsumerStatefulWidget {
  const TaskDetailsScreen({super.key, required this.task});

  final CachedAssignment task;

  @override
  ConsumerState<TaskDetailsScreen> createState() => _TaskDetailsScreenState();
}

class _TaskDetailsScreenState extends ConsumerState<TaskDetailsScreen> {
  late CachedAssignment _task;
  bool _busy = false;
  String? _msg;

  @override
  void initState() {
    super.initState();
    _task = widget.task;
  }

  Future<void> _startCleanup() async {
    final userId = ref.read(staffAuthProvider).session?.userId;
    if (userId == null) return;
    setState(() => _busy = true);
    final db = ref.read(staffDatabaseProvider);
    final engine = StaffSyncEngine(db, ref.read(staffApiProvider));
    await engine.queueStartAssignment(userId: userId, task: _task);
    final summary = await engine.syncAll(userId);
    final updated = (await db.getAssignmentsForUser(userId))
        .where((a) => a.assignmentId == _task.assignmentId)
        .firstOrNull;
    if (mounted) {
      setState(() {
        if (updated != null) _task = updated;
        _busy = false;
        _msg = summary.rejectedStaleCount > 0
            ? summary.messages.join('\n')
            : summary.syncedCount > 0
                ? 'Task started & synced.'
                : 'Task started offline and queued for sync.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(staffStringsProvider);
    final isTestBinding = WidgetsBinding.instance.runtimeType.toString().contains('Test');
    final canStart =
        _task.assignmentStatus == 'active' || _task.assignmentStatus == 'rework_required';
    final hasCoords = _task.targetLat != null && _task.targetLng != null;

    return Scaffold(
      appBar: AppBar(title: Text(_task.trackingNumber)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_msg != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Card(
                color: Colors.teal.shade50,
                child: Padding(padding: const EdgeInsets.all(12), child: Text(_msg!)),
              ),
            ),
          if (hasCoords) ...[
            Card(
              clipBehavior: Clip.antiAlias,
              child: SizedBox(
                height: 170,
                child: FlutterMap(
                  options: MapOptions(
                    initialCenter: LatLng(_task.targetLat!, _task.targetLng!),
                    initialZoom: 15.5,
                  ),
                  children: [
                    if (!isTestBinding)
                      TileLayer(
                        urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                        userAgentPackageName: 'org.kmc.cleancity.staff',
                      ),
                    MarkerLayer(
                      markers: [
                        Marker(
                          point: LatLng(_task.targetLat!, _task.targetLng!),
                          width: 40,
                          height: 40,
                          child: const Icon(Icons.location_on, color: Color(0xFFB91C1C), size: 38),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Assignment Status: ${s.statusLabel(_task.assignmentStatus)}',
                    style: const TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF0F2D52)),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _task.wardLabel != null
                        ? 'Ward: ${_task.wardLabel} (Provisional unless KMC confirmed)'
                        : 'Ward: Pending official boundary classification',
                  ),
                  const SizedBox(height: 4),
                  Text('Landmark: ${_task.landmarkText ?? 'Not specified'}'),
                  const SizedBox(height: 4),
                  Text(
                    hasCoords
                        ? 'GPS Location: ${_task.targetLat!.toStringAsFixed(5)}, ${_task.targetLng!.toStringAsFixed(5)}'
                        : 'GPS Location: Unavailable',
                  ),
                  const SizedBox(height: 6),
                  Text('Instructions: ${_task.instructions ?? 'Standard ward cleanup protocol'}'),
                  const SizedBox(height: 6),
                  Text('Description: ${_task.description ?? 'None'}'),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  onPressed: () => context.push('/task-map', extra: _task),
                  icon: const Icon(Icons.map_outlined),
                  label: const Text('Full Map'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  onPressed: hasCoords
                      ? () => _openExternalDirections(
                            context,
                            _task.targetLat,
                            _task.targetLng,
                            _task.trackingNumber,
                          )
                      : null,
                  icon: const Icon(Icons.directions),
                  label: const Text('Navigate'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (canStart)
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
              onPressed: _busy ? null : _startCleanup,
              child: Text(s.startCleanup),
            ),
          const SizedBox(height: 12),
          FilledButton.tonal(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: () => context.push('/checklist', extra: _task),
            child: const Text('Task Checklist'),
          ),
          const SizedBox(height: 12),
          FilledButton.tonal(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: () => context.push('/evidence', extra: _task),
            child: const Text('Capture Before / After Evidence'),
          ),
          const SizedBox(height: 12),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
            onPressed: () => context.push('/complete-task', extra: _task),
            child: Text(s.submitCompletion),
          ),
        ],
      ),
    );
  }
}

class TaskMapScreen extends StatelessWidget {
  const TaskMapScreen({super.key, required this.task});

  final CachedAssignment task;

  @override
  Widget build(BuildContext context) {
    final isTestBinding = WidgetsBinding.instance.runtimeType.toString().contains('Test');
    final hasCoords = task.targetLat != null && task.targetLng != null;
    final targetPoint = hasCoords ? LatLng(task.targetLat!, task.targetLng!) : const LatLng(16.9891, 82.2475);

    return Scaffold(
      appBar: AppBar(title: Text('Assigned Site — ${task.trackingNumber}')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            clipBehavior: Clip.antiAlias,
            child: SizedBox(
              height: 300,
              child: FlutterMap(
                options: MapOptions(
                  initialCenter: targetPoint,
                  initialZoom: hasCoords ? 16.0 : 13.0,
                ),
                children: [
                  if (!isTestBinding)
                    TileLayer(
                      urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                      userAgentPackageName: 'org.kmc.cleancity.staff',
                    ),
                  if (hasCoords)
                    MarkerLayer(
                      markers: [
                        Marker(
                          point: targetPoint,
                          width: 44,
                          height: 44,
                          child: const Icon(Icons.location_on, color: Color(0xFFB91C1C), size: 42),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    task.wardLabel ?? 'Ward: Pending classification',
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: Color(0xFF0F2D52)),
                  ),
                  const SizedBox(height: 6),
                  Text('Landmark: ${task.landmarkText ?? 'See complaint notes'}'),
                  const SizedBox(height: 6),
                  Text(
                    hasCoords
                        ? 'Coordinates: ${task.targetLat!.toStringAsFixed(6)}, ${task.targetLng!.toStringAsFixed(6)}'
                        : 'Coordinates unavailable on this record.',
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                  ),
                  if (task.locationAccuracyM != null) ...[
                    const SizedBox(height: 4),
                    Text('Reported GPS Accuracy: ±${task.locationAccuracyM!.toStringAsFixed(1)} m'),
                  ],
                  const SizedBox(height: 8),
                  Text('Notes: ${task.description ?? 'No additional notes'}'),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
            onPressed: hasCoords
                ? () => _openExternalDirections(
                      context,
                      task.targetLat,
                      task.targetLng,
                      task.trackingNumber,
                    )
                : null,
            icon: const Icon(Icons.directions),
            label: const Text('Open Turn-by-Turn Navigation'),
          ),
          const SizedBox(height: 10),
          const Text(
            'Verify site location visually against citizen report details upon arrival before capturing BEFORE evidence.',
            style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
          ),
        ],
      ),
    );
  }
}
