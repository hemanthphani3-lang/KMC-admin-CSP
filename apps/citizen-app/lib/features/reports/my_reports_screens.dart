import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import '../../core/network/supabase_api_client.dart';
import '../../core/providers.dart';
import '../../data/local/citizen_database.dart';

class MyReportsScreen extends ConsumerWidget {
  const MyReportsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(appStringsProvider);
    return Scaffold(
      appBar: AppBar(title: Text(s.myReports)),
      body: const MyReportsView(),
    );
  }
}

class MyReportsView extends ConsumerStatefulWidget {
  const MyReportsView({super.key});

  @override
  ConsumerState<MyReportsView> createState() => _MyReportsViewState();
}

class _MyReportsViewState extends ConsumerState<MyReportsView> {
  List<Map<String, dynamic>> _reports = [];
  bool _loading = true;
  String? _offlineNotice;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _offlineNotice = null;
    });
    final userId = ref.read(citizenAuthProvider).session?.userId;
    final db = ref.read(citizenDatabaseProvider);
    final api = ref.read(supabaseApiProvider);

    try {
      final rows = await api.fetchMyReports();
      if (userId != null) {
        await db.replaceCachedReports(
          userId,
          rows
              .map(
                (r) => CachedReportsCompanion(
                  id: Value(r['id'] as String),
                  userId: Value(userId),
                  trackingNumber: Value(r['tracking_number'] as String),
                  status: Value(r['status'] as String),
                  priority: Value(r['priority'] as String),
                  categoryNameEn: Value(
                    ((r['waste_categories'] as Map<String, dynamic>?)?['name_en'] as String?) ?? 'Waste',
                  ),
                  categoryNameTe: Value(
                    ((r['waste_categories'] as Map<String, dynamic>?)?['name_te'] as String?) ?? 'వ్యర్థం',
                  ),
                  description: Value(r['description'] as String?),
                  wardLabel: Value(
                    (r['wards'] as Map<String, dynamic>?)?['ward_code'] as String?,
                  ),
                  geographyConfirmed: Value(r['geography_confirmed'] == true),
                  submittedAt: Value(DateTime.parse(r['submitted_at'] as String)),
                  version: Value((r['version'] as int?) ?? 1),
                ),
              )
              .toList(),
        );
      }
      if (mounted) setState(() => _reports = rows);
    } on ApiFailure catch (e) {
      if (userId != null) {
        final cached = await db.getCachedReportsForUser(userId);
        if (mounted) {
          setState(() {
            _offlineNotice = '${e.message} Showing cached offline records.';
            _reports = cached
                .map((c) => {
                      'id': c.id,
                      'tracking_number': c.trackingNumber,
                      'status': c.status,
                      'priority': c.priority,
                      'description': c.description,
                      'geography_confirmed': c.geographyConfirmed,
                      'submitted_at': c.submittedAt.toIso8601String(),
                      'version': c.version,
                      'waste_categories': {'name_en': c.categoryNameEn, 'name_te': c.categoryNameTe},
                      'wards': c.wardLabel != null ? {'ward_code': c.wardLabel} : null,
                    })
                .toList();
          });
        }
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(appStringsProvider);
    return RefreshIndicator(
      onRefresh: _load,
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_offlineNotice != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Card(
                      color: const Color(0xFFFFFBEB),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          _offlineNotice!,
                          style: const TextStyle(color: Color(0xFFB45309), fontSize: 12),
                        ),
                      ),
                    ),
                  ),
                if (_reports.isEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(14),
                            decoration: const BoxDecoration(
                              color: Color(0xFFEEF4FA),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(Icons.assignment_outlined, size: 32, color: Color(0xFF0F2D52)),
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            'No waste complaints submitted yet',
                            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            'Submit a geotagged photo report and track every verification and cleanup step here.',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                          ),
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            onPressed: () => context.push('/report').then((_) => _load()),
                            icon: const Icon(Icons.add_a_photo_outlined, size: 18),
                            label: Text(s.reportWaste),
                          ),
                        ],
                      ),
                    ),
                  ),
                ..._reports.map((r) {
                  final cat = ((r['waste_categories'] as Map<String, dynamic>?)?['name_en']) ?? 'Waste';
                  final status = r['status'] as String;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Card(
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                        title: Text(
                          r['tracking_number'] as String,
                          style: const TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF0F2D52)),
                        ),
                        subtitle: Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text('$cat\nStatus: ${s.statusLabel(status)}'),
                        ),
                        isThreeLine: true,
                        trailing: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: status == 'resolved'
                                ? const Color(0xFFECFDF5)
                                : const Color(0xFFEEF4FA),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            s.statusLabel(status),
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: status == 'resolved'
                                  ? const Color(0xFF047857)
                                  : const Color(0xFF0F2D52),
                            ),
                          ),
                        ),
                        onTap: () => context.push('/report-details', extra: r),
                      ),
                    ),
                  );
                }),
              ],
            ),
    );
  }
}

class ReportDetailsScreen extends ConsumerStatefulWidget {
  const ReportDetailsScreen({super.key, required this.report});

  final Map<String, dynamic> report;

  @override
  ConsumerState<ReportDetailsScreen> createState() => _ReportDetailsScreenState();
}

class _ReportDetailsScreenState extends ConsumerState<ReportDetailsScreen> {
  final _reopenCtrl = TextEditingController();
  String? _msg;

  Future<void> _reopen() async {
    if (_reopenCtrl.text.trim().length < 10) {
      setState(() => _msg = 'Reopen reason must be at least 10 characters.');
      return;
    }
    try {
      await ref.read(supabaseApiProvider).callEdgeFunction('reopen-citizen-report', {
        'reportId': widget.report['id'],
        'expectedVersion': widget.report['version'] ?? 1,
        'reasonText': _reopenCtrl.text.trim(),
      });
      if (mounted) {
        setState(() => _msg = 'Report reopened for municipal re-review.');
      }
    } on ApiFailure catch (e) {
      setState(() => _msg = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(appStringsProvider);
    final r = widget.report;
    final status = r['status'] as String;

    return Scaffold(
      appBar: AppBar(title: Text(r['tracking_number'] as String)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_msg != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(_msg!, style: const TextStyle(color: Colors.teal)),
            ),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Status: ${s.statusLabel(status)}',
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  Text('Description: ${(r['description'] as String?) ?? 'None'}'),
                  const SizedBox(height: 6),
                  Text(
                    'Ward: ${((r['wards'] as Map<String, dynamic>?)?['ward_name_en'] as String?) ?? 'Pending Assignment'} · ${r['out_of_jurisdiction'] == true ? 'Outside Confirmed KMC Boundary' : (r['geography_confirmed'] == true ? 'Confirmed Official Boundary' : 'Unconfirmed / Draft Ward Classification')}',
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.tonal(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: () => context.push('/timeline/${r['id']}'),
            child: const Text('View Status Timeline'),
          ),
          if (status == 'resolved') ...[
            const SizedBox(height: 20),
            TextField(
              controller: _reopenCtrl,
              decoration: const InputDecoration(
                labelText: 'Reopen Reason (minimum 10 characters)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: _reopen,
              child: const Text('Reopen Complaint'),
            ),
          ],
        ],
      ),
    );
  }
}

class StatusTimelineScreen extends ConsumerWidget {
  const StatusTimelineScreen({super.key, required this.reportId});

  final String reportId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(appStringsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Status Timeline')),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: ref.read(supabaseApiProvider).fetchReportTimeline(reportId),
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(child: Text('${snap.error}'));
          }
          final rows = snap.data ?? [];
          if (rows.isEmpty) {
            return const Center(child: Text('No status transitions recorded yet.'));
          }
          return ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: rows.length,
            itemBuilder: (ctx, idx) {
              final item = rows[idx];
              return Card(
                child: ListTile(
                  leading: CircleAvatar(child: Text('${idx + 1}')),
                  title: Text(s.statusLabel(item['to_status'] as String)),
                  subtitle: Text(
                    'Role: ${item['actor_role']} · ${item['created_at']}\n${item['reason_text'] ?? ''}',
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class NearbyApprovedScreen extends ConsumerWidget {
  const NearbyApprovedScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(appStringsProvider);
    return Scaffold(
      appBar: AppBar(title: Text(s.nearbyApproved)),
      body: const NearbyApprovedView(),
    );
  }
}

class NearbyApprovedView extends ConsumerStatefulWidget {
  const NearbyApprovedView({super.key});

  @override
  ConsumerState<NearbyApprovedView> createState() => _NearbyApprovedViewState();
}

class _NearbyApprovedViewState extends ConsumerState<NearbyApprovedView> {
  late Future<List<Map<String, dynamic>>> _future;

  @override
  void initState() {
    super.initState();
    _future = ref.read(supabaseApiProvider).fetchNearbyApprovedReports(lat: 16.9891, lng: 82.2475);
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(appStringsProvider);
    final isTestBinding = WidgetsBinding.instance.runtimeType.toString().contains('Test');

    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snap.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text('${snap.error}'),
            ),
          );
        }
        final rows = snap.data ?? [];
        final markers = rows
            .where((r) => r['approx_lat'] != null && r['approx_lng'] != null)
            .map(
              (r) => Marker(
                point: LatLng(
                  (r['approx_lat'] as num).toDouble(),
                  (r['approx_lng'] as num).toDouble(),
                ),
                width: 34,
                height: 34,
                child: const Icon(Icons.location_on, color: Color(0xFF0F2D52), size: 30),
              ),
            )
            .toList();

        return RefreshIndicator(
          onRefresh: () async {
            setState(() {
              _future = ref
                  .read(supabaseApiProvider)
                  .fetchNearbyApprovedReports(lat: 16.9891, lng: 82.2475);
            });
            await _future;
          },
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                clipBehavior: Clip.antiAlias,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: 230,
                      child: FlutterMap(
                        options: const MapOptions(
                          initialCenter: LatLng(16.9891, 82.2475),
                          initialZoom: 13.0,
                        ),
                        children: [
                          if (!isTestBinding)
                            TileLayer(
                              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                              userAgentPackageName: 'org.kmc.cleancity.citizen',
                            ),
                          MarkerLayer(markers: markers),
                        ],
                      ),
                    ),
                    Container(
                      color: const Color(0xFFF8FAFC),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      child: Text(
                        '${rows.length} anonymized public report(s) within 2 km of Kakinada center',
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              if (rows.isEmpty)
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(
                      child: Text(
                        'No nearby verified sanitation reports found.',
                        style: TextStyle(color: Color(0xFF64748B)),
                      ),
                    ),
                  ),
                ),
              ...rows.map(
                (r) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Card(
                    child: ListTile(
                      leading: const CircleAvatar(
                        backgroundColor: Color(0xFFEEF4FA),
                        child: Icon(Icons.pin_drop_outlined, color: Color(0xFF0F2D52), size: 20),
                      ),
                      title: Text(
                        '${r['category_name_en']} (${r['tracking_prefix']})',
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                      ),
                      subtitle: Text(
                        'Status: ${s.statusLabel(r['status'] as String)} · Ward: ${r['ward_name_en'] ?? 'Pending Assignment'}${r['ward_name_en'] != null ? (r['geography_confirmed'] == true ? ' (Verified)' : ' (Unconfirmed Boundary)') : ''}',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
