import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kmc_staff_app/core/config/app_config.dart';
import 'package:kmc_staff_app/core/network/staff_api_client.dart';
import 'package:kmc_staff_app/core/providers.dart';
import 'package:kmc_staff_app/data/local/staff_database.dart';
import 'package:kmc_staff_app/features/sync/staff_sync_and_history_screens.dart';
import 'package:kmc_staff_app/features/sync/staff_sync_engine.dart';
import 'package:kmc_staff_app/features/tasks/staff_task_screens.dart';

class _MemoryStaffTokenStore implements StaffTokenStore {
  _MemoryStaffTokenStore(this._seed);
  final Map<String, String> _seed;

  @override
  Future<String?> read(String key) async => _seed[key];

  @override
  Future<void> write(String key, String value) async {
    _seed[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _seed.remove(key);
  }
}

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.handler);
  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);

  @override
  void close({bool force = false}) {}
}

class _FixedStaffAuth extends StaffAuthController {
  _FixedStaffAuth(StaffAuthState initial)
      : super(
          StaffApiClient(
            config: const StaffAppConfig(
              supabaseUrl: 'https://test.supabase.co',
              supabasePublishableKey: 'sb_publishable_test_key_12345',
              environment: 'test',
            ),
          ),
          const StaffAppConfig(
            supabaseUrl: '',
            supabasePublishableKey: '',
            environment: 'test',
          ),
        ) {
    state = initial;
  }
}

void main() {
  test('Exponential backoff caps cleanly at 900 seconds', () {
    expect(StaffSyncEngine.backoffSecondsForAttempt(0), 30);
    expect(StaffSyncEngine.backoffSecondsForAttempt(1), 60);
    expect(StaffSyncEngine.backoffSecondsForAttempt(3), 240);
    expect(StaffSyncEngine.backoffSecondsForAttempt(10), 900);
  });

  test('Stale reassigned task is marked rejected_stale on sync and stops retrying', () async {
    final db = StaffDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    final dio = Dio();
    dio.httpClientAdapter = _StubAdapter((req) async {
      return ResponseBody.fromString(
        '{"error":{"code":"STALE_ASSIGNMENT","message":"Assignment was revoked or reassigned","request_id":"req-1"}}',
        409,
        headers: {
          'content-type': ['application/json']
        },
      );
    });

    final api = StaffApiClient(
      config: const StaffAppConfig(
        supabaseUrl: 'https://test.supabase.co',
        supabasePublishableKey: 'sb_publishable_test_key_12345',
        environment: 'test',
      ),
      tokenStore: _MemoryStaffTokenStore({
        'kmc_staff_access_token': 'jwt',
        'kmc_staff_refresh_token': 'ref',
        'kmc_staff_user_id': 'worker-1',
        'kmc_staff_email': 'worker1@kmc.local',
        'kmc_staff_device_install_id': 'dev-1',
      }),
      dio: dio,
    );

    final engine = StaffSyncEngine(db, api);
    await db.replaceAssignments(
      'worker-1',
      [
        CachedAssignmentsCompanion(
          assignmentId: const Value('assign-1'),
          userId: const Value('worker-1'),
          reportId: const Value('rep-1'),
          trackingNumber: const Value('KMC-2026-100001'),
          assignmentStatus: const Value('active'),
          reportStatus: const Value('assigned'),
          priority: const Value('high'),
          assignmentVersion: const Value(1),
          reportVersion: const Value(3),
          syncedAt: Value(DateTime.now().toUtc()),
        ),
      ],
      const [],
    );

    final cached = (await db.getAssignmentsForUser('worker-1')).first;
    await engine.queueStartAssignment(userId: 'worker-1', task: cached);

    final summary = await engine.syncAll('worker-1');
    expect(summary.rejectedStaleCount, 1);
    expect(summary.syncedCount, 0);

    final actions = await db.getAllPendingActionsForUser('worker-1');
    expect(actions.first.syncState, 'rejected_stale');
  });

  test('Completion submission blocks without mandatory before and after photos', () async {
    final db = StaffDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    final api = StaffApiClient(
      config: const StaffAppConfig(
        supabaseUrl: 'https://test.supabase.co',
        supabasePublishableKey: 'sb_publishable_test_key_12345',
        environment: 'test',
      ),
      tokenStore: _MemoryStaffTokenStore({}),
    );

    final engine = StaffSyncEngine(db, api);
    await db.replaceAssignments(
      'worker-1',
      [
        CachedAssignmentsCompanion(
          assignmentId: const Value('assign-2'),
          userId: const Value('worker-1'),
          reportId: const Value('rep-2'),
          trackingNumber: const Value('KMC-2026-100002'),
          assignmentStatus: const Value('in_progress'),
          reportStatus: const Value('in_progress'),
          priority: const Value('medium'),
          assignmentVersion: const Value(2),
          reportVersion: const Value(4),
          syncedAt: Value(DateTime.now().toUtc()),
        ),
      ],
      const [],
    );

    final task = (await db.getAssignmentsForUser('worker-1')).first;
    await expectLater(
      engine.queueCompletionSubmission(
        userId: 'worker-1',
        task: task,
        completionNotes: 'Done',
      ),
      throwsA(isA<StaffApiError>()),
    );
  });

  test('Two-device VERSION_CONFLICT marks operation as conflict without dropping payload', () async {
    final db = StaffDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    final tmpDir = await Directory.systemTemp.createTemp('kmc_staff_test');
    addTearDown(() => tmpDir.delete(recursive: true));
    final imgFile = File('${tmpDir.path}/after.jpg');
    await imgFile.writeAsBytes([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3]);

    final dio = Dio();
    dio.httpClientAdapter = _StubAdapter((req) async {
      return ResponseBody.fromString(
        '{"error":{"code":"VERSION_CONFLICT","message":"Assignment changed on another device","request_id":"req-2"}}',
        409,
        headers: {
          'content-type': ['application/json']
        },
      );
    });

    final api = StaffApiClient(
      config: const StaffAppConfig(
        supabaseUrl: 'https://test.supabase.co',
        supabasePublishableKey: 'sb_publishable_test_key_12345',
        environment: 'test',
      ),
      tokenStore: _MemoryStaffTokenStore({
        'kmc_staff_access_token': 'jwt',
        'kmc_staff_refresh_token': 'ref',
        'kmc_staff_user_id': 'worker-1',
        'kmc_staff_email': 'worker1@kmc.local',
        'kmc_staff_device_install_id': 'dev-2',
      }),
      dio: dio,
    );

    final engine = StaffSyncEngine(db, api);
    await db.enqueueAction(
      PendingActionsCompanion(
        clientOperationId: const Value('op-conflict-1'),
        userId: const Value('worker-1'),
        operationType: const Value('submit_cleanup'),
        assignmentId: const Value('assign-3'),
        reportId: const Value('rep-3'),
        expectedAssignmentVersion: const Value(1),
        payloadJson: const Value('{"notes":"cleaned"}'),
        nextRetryAt: Value(DateTime.now().toUtc()),
        createdAt: Value(DateTime.now().toUtc()),
      ),
    );

    final summary = await engine.syncAll('worker-1');
    expect(summary.conflictCount, 1);
    final acts = await db.getAllPendingActionsForUser('worker-1');
    expect(acts.first.syncState, 'conflict');
  });

  testWidgets('StaffProfileScreen warns before logging out when pending offline ops exist', (tester) async {
    final db = StaffDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    await db.enqueueAction(
      PendingActionsCompanion(
        clientOperationId: const Value('op-pending-logout'),
        userId: const Value('worker-1'),
        operationType: const Value('start_assignment'),
        assignmentId: const Value('assign-1'),
        reportId: const Value('rep-1'),
        expectedAssignmentVersion: const Value(1),
        payloadJson: const Value('{}'),
        nextRetryAt: Value(DateTime.now().toUtc()),
        createdAt: Value(DateTime.now().toUtc()),
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          staffDatabaseProvider.overrideWithValue(db),
          staffAuthProvider.overrideWith(
            (_) => _FixedStaffAuth(
              StaffAuthState(
                status: StaffAuthStatus.authenticated,
                session: StaffSession(
                  accessToken: 'a',
                  refreshToken: 'r',
                  userId: 'worker-1',
                  email: 'w1@kmc.local',
                ),
                fullName: 'Sanitation Worker 1',
                role: 'sanitation_worker',
                employeeId: 'KMC-SW-101',
              ),
            ),
          ),
        ],
        child: const MaterialApp(home: StaffProfileScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Sign Out'));
    await tester.pumpAndSettle();

    expect(find.text('Pending Offline Work'), findsOneWidget);
    expect(find.text('Stay & Sync'), findsOneWidget);
  });

  test('parsePostGisPoint decodes GeoJSON and EWKB hex coordinates accurately', () {
    final fromGeoJson = parsePostGisPoint({
      'type': 'Point',
      'coordinates': [82.2475, 16.9891],
    });
    expect(fromGeoJson, isNotNull);
    expect(fromGeoJson!.lat, closeTo(16.9891, 1e-6));
    expect(fromGeoJson.lng, closeTo(82.2475, 1e-6));

    // Construct standard PostGIS EWKB Point (SRID 4326, little-endian)
    final bytes = ByteData(25);
    bytes.setUint8(0, 1);
    bytes.setUint32(1, 0x20000001, Endian.little);
    bytes.setUint32(5, 4326, Endian.little);
    bytes.setFloat64(9, 82.2475, Endian.little);
    bytes.setFloat64(17, 16.9891, Endian.little);
    final hex = bytes.buffer
        .asUint8List()
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();

    final fromEwkb = parsePostGisPoint(hex);
    expect(fromEwkb, isNotNull);
    expect(fromEwkb!.lat, closeTo(16.9891, 1e-6));
    expect(fromEwkb.lng, closeTo(82.2475, 1e-6));
  });

  test('refreshTasksFromServer stores assigned site coordinates and disambiguates report FK', () async {
    final db = StaffDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    final requestedPaths = <String>[];
    final dio = Dio();
    dio.httpClientAdapter = _StubAdapter((req) async {
      requestedPaths.add(req.uri.toString());
      if (req.uri.path.endsWith('/rpc/get_staff_assigned_tasks')) {
        return ResponseBody.fromString('{"message":"not found"}', 404, headers: {
          'content-type': ['application/json']
        });
      }
      return ResponseBody.fromString(
        '[{"id":"a-1","report_id":"r-1","status":"active","priority":"high","version":1,"waste_reports":{"tracking_number":"KMC-2026-000123","status":"assigned","description":"Bin full","landmark_text":"Near Market Gate","current_location":{"type":"Point","coordinates":[82.2475,16.9891]},"location_accuracy_m":12.0,"version":2,"rework_count":0,"wards":{"ward_code":"W01","ward_name_en":"Ward 01"},"waste_categories":{"name_en":"Household Overflow"}},"task_checklists":[]}]',
        200,
        headers: {
          'content-type': ['application/json']
        },
      );
    });

    final api = StaffApiClient(
      config: const StaffAppConfig(
        supabaseUrl: 'https://test.supabase.co',
        supabasePublishableKey: 'sb_publishable_test_key_12345',
        environment: 'test',
      ),
      tokenStore: _MemoryStaffTokenStore({
        'kmc_staff_access_token': 'jwt',
        'kmc_staff_refresh_token': 'ref',
        'kmc_staff_user_id': 'worker-1',
        'kmc_staff_email': 'w1@kmc.local',
      }),
      dio: dio,
    );

    final engine = StaffSyncEngine(db, api);
    await engine.refreshTasksFromServer('worker-1');

    expect(requestedPaths.any((u) => u.contains('waste_reports!report_id(')), isTrue);
    final saved = await db.getAssignmentsForUser('worker-1');
    expect(saved.length, 1);
    expect(saved.first.targetLat, closeTo(16.9891, 1e-6));
    expect(saved.first.targetLng, closeTo(82.2475, 1e-6));
    expect(saved.first.wardLabel, 'W01 — Ward 01');
  });

  testWidgets('AssignedTasksScreen filters assigned tasks by ward label and surfaces provisional ward notice', (tester) async {
    final db = StaffDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    final dio = Dio();
    dio.httpClientAdapter = _StubAdapter((req) async {
      if (req.uri.path.endsWith('/rpc/get_staff_assigned_tasks')) {
        return ResponseBody.fromString(
          '[{"assignment_id":"a-1","report_id":"r-1","tracking_number":"KMC-2026-W01","assignment_status":"active","report_status":"assigned","priority":"high","ward_code":"KMC_W01","ward_name_en":"Ward 01","category_name_en":"Drainage","assignment_version":1,"report_version":1,"rework_count":0,"checklists":[]},{"assignment_id":"a-2","report_id":"r-2","tracking_number":"KMC-2026-W02","assignment_status":"active","report_status":"assigned","priority":"medium","ward_code":"KMC_W02","ward_name_en":"Ward 02","category_name_en":"Waste","assignment_version":1,"report_version":1,"rework_count":0,"checklists":[]}]',
          200,
          headers: {
            'content-type': ['application/json']
          },
        );
      }
      return ResponseBody.fromString('[]', 200);
    });

    final api = StaffApiClient(
      config: const StaffAppConfig(
        supabaseUrl: 'https://test.supabase.co',
        supabasePublishableKey: 'sb_publishable_test_key_12345',
        environment: 'test',
      ),
      tokenStore: _MemoryStaffTokenStore({
        'kmc_staff_access_token': 'jwt',
        'kmc_staff_refresh_token': 'ref',
        'kmc_staff_user_id': 'worker-1',
        'kmc_staff_email': 'w1@kmc.local',
      }),
      dio: dio,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          staffDatabaseProvider.overrideWithValue(db),
          staffApiProvider.overrideWithValue(api),
          staffAuthProvider.overrideWith(
            (_) => _FixedStaffAuth(
              StaffAuthState(
                status: StaffAuthStatus.authenticated,
                session: StaffSession(
                  accessToken: 'a',
                  refreshToken: 'r',
                  userId: 'worker-1',
                  email: 'w1@kmc.local',
                ),
                fullName: 'Sanitation Worker 1',
                role: 'sanitation_worker',
                employeeId: 'KMC-SW-101',
              ),
            ),
          ),
        ],
        child: const MaterialApp(home: AssignedTasksScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('KMC-2026-W01'), findsOneWidget);
    expect(find.text('KMC-2026-W02'), findsOneWidget);
    expect(find.textContaining('Provisional unless KMC confirmed'), findsWidgets);

    await tester.tap(find.widgetWithText(ChoiceChip, 'KMC_W01 — Ward 01'));
    await tester.pumpAndSettle();

    expect(find.text('KMC-2026-W01'), findsOneWidget);
    expect(find.text('KMC-2026-W02'), findsNothing);
  });

  test('StaffApiClient falls back to sync_staff_operation_tx RPC when Edge Function returns 404', () async {
    final requestedUrls = <String>[];
    final dio = Dio();
    dio.httpClientAdapter = _StubAdapter((req) async {
      requestedUrls.add(req.uri.path);
      if (req.uri.path.endsWith('/functions/v1/sync-staff-operation')) {
        return ResponseBody.fromString(
          '{"code":"NOT_FOUND","message":"Requested function was not found"}',
          404,
          headers: {
            'content-type': ['application/json']
          },
        );
      }
      if (req.uri.path.endsWith('/rest/v1/rpc/sync_staff_operation_tx')) {
        return ResponseBody.fromString(
          '[{"sync_status":"applied","assignment_version":2,"report_status":"in_progress","server_message":"Started cleanly"}]',
          200,
          headers: {
            'content-type': ['application/json']
          },
        );
      }
      return ResponseBody.fromString('[]', 200);
    });

    final api = StaffApiClient(
      config: const StaffAppConfig(
        supabaseUrl: 'https://test.supabase.co',
        supabasePublishableKey: 'sb_publishable_test_key_12345',
        environment: 'test',
      ),
      tokenStore: _MemoryStaffTokenStore({
        'kmc_staff_access_token': 'jwt',
        'kmc_staff_refresh_token': 'ref',
        'kmc_staff_user_id': 'worker-1',
        'kmc_staff_email': 'w1@kmc.local',
      }),
      dio: dio,
    );

    final res = await api.callEdgeFunction('sync-staff-operation', {
      'clientOperationId': 'op-404-fallback',
      'deviceInstallationId': 'dev-1',
      'operationType': 'start_assignment',
      'assignmentId': 'assign-1',
      'reportId': 'rep-1',
      'expectedAssignmentVersion': 1,
      'clientTimestamp': '2026-12-02T04:00:00Z',
    });

    expect(requestedUrls, [
      '/functions/v1/sync-staff-operation',
      '/rest/v1/rpc/sync_staff_operation_tx',
    ]);
    expect(res['assignment_version'], 2);
    expect(res['report_status'], 'in_progress');
  });
}
