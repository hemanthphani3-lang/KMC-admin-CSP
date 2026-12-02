import 'dart:io';
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kmc_citizen_app/core/config/app_config.dart';
import 'package:kmc_citizen_app/core/l10n/app_strings.dart';
import 'package:kmc_citizen_app/core/network/supabase_api_client.dart';
import 'package:kmc_citizen_app/core/providers.dart';
import 'package:kmc_citizen_app/data/local/citizen_database.dart';
import 'package:kmc_citizen_app/features/home/home_screen.dart';
import 'package:kmc_citizen_app/features/reporting/report_draft_service.dart';
import 'package:kmc_citizen_app/features/reporting/report_screens.dart';
import 'package:kmc_citizen_app/features/reports/my_reports_screens.dart';

class _InMemoryTokenStore implements TokenStore {
  _InMemoryTokenStore(this._seed);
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

class _FixedAuthNotifier extends CitizenAuthController {
  _FixedAuthNotifier(CitizenAuthState initial)
      : super(
          SupabaseApiClient(
            config: const AppConfig(
              supabaseUrl: 'https://test.supabase.co',
              supabasePublishableKey: 'sb_publishable_test_key_12345',
              environment: 'test',
            ),
          ),
          const AppConfig(
            supabaseUrl: '',
            supabasePublishableKey: '',
            environment: 'test',
          ),
        ) {
    state = initial;
  }
}

void main() {
  test('Drift draft persistence preserves original vs corrected coordinates and idempotency key', () async {
    final db = CitizenDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    final api = SupabaseApiClient(
      config: const AppConfig(
        supabaseUrl: 'https://example.supabase.co',
        supabasePublishableKey: 'sb_publishable_test_key_12345',
        environment: 'test',
      ),
      tokenStore: _InMemoryTokenStore({
        'kmc_citizen_access_token': 'jwt',
        'kmc_citizen_refresh_token': 'ref',
        'kmc_citizen_user_id': 'cit-1',
        'kmc_citizen_email': 'cit@example.org',
        'kmc_citizen_email_confirmed': 'true',
      }),
    );

    final svc = ReportDraftService(db, api);
    final saved = await svc.saveDraft(
      userId: 'cit-1',
      categoryId: 'cat-1',
      originalLat: 16.9891,
      originalLng: 82.2475,
      currentLat: 16.9905,
      currentLng: 82.2480,
      accuracyM: 22.5,
      locationSource: 'manual_pin',
      description: 'Overflowing roadside bin',
    );

    final pending = await db.getPendingDraftsForUser('cit-1');
    expect(pending.length, 1);
    expect(pending.first.idempotencyKey, saved.idempotencyKey);
    expect(pending.first.originalLat, 16.9891);
    expect(pending.first.currentLat, 16.9905);
    expect(pending.first.locationSource, 'manual_pin');
  });

  test('submitDraft retains failed_retryable on network outage and succeeds idempotently on retry', () async {
    final db = CitizenDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    var failNext = true;
    final dio = Dio();
    dio.httpClientAdapter = _StubAdapter((req) async {
      if (failNext) {
        throw DioException(
          requestOptions: req,
          type: DioExceptionType.connectionError,
        );
      }
      return ResponseBody.fromString(
        '{"report_id":"r-1","tracking_number":"KMC-2026-100001","status":"submitted","is_idempotent_replay":false}',
        201,
        headers: {
          'content-type': ['application/json']
        },
      );
    });

    final api = SupabaseApiClient(
      config: const AppConfig(
        supabaseUrl: 'https://example.supabase.co',
        supabasePublishableKey: 'sb_publishable_test_key_12345',
        environment: 'test',
      ),
      tokenStore: _InMemoryTokenStore({
        'kmc_citizen_access_token': 'jwt',
        'kmc_citizen_refresh_token': 'ref',
        'kmc_citizen_user_id': 'cit-1',
        'kmc_citizen_email': 'cit@example.org',
        'kmc_citizen_email_confirmed': 'true',
      }),
      dio: dio,
    );

    final svc = ReportDraftService(db, api);
    final draft = await svc.saveDraft(
      userId: 'cit-1',
      categoryId: 'cat-1',
      originalLat: 16.98,
      originalLng: 82.24,
      currentLat: 16.98,
      currentLng: 82.24,
    );

    await expectLater(svc.submitDraft(draft), throwsA(isA<ApiFailure>()));
    final afterFail = await db.getPendingDraftsForUser('cit-1');
    expect(afterFail.first.draftStatus, 'failed_retryable');
    expect(afterFail.first.idempotencyKey, draft.idempotencyKey);

    failNext = false;
    final res = await svc.submitDraft(afterFail.first);
    expect(res['tracking_number'], 'KMC-2026-100001');
    final afterSuccess = await db.getPendingDraftsForUser('cit-1');
    expect(afterSuccess, isEmpty);
  });

  testWidgets('HomeScreen disables Report Waste when account is suspended and displays warning', (tester) async {
    final db = CitizenDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          citizenDatabaseProvider.overrideWithValue(db),
          citizenAuthProvider.overrideWith(
            (_) => _FixedAuthNotifier(
              CitizenAuthState(
                status: CitizenAuthStatus.suspended,
                session: AuthSession(
                  accessToken: 'a',
                  refreshToken: 'r',
                  userId: 'cit-susp',
                  email: 's@example.org',
                  emailConfirmed: true,
                ),
                accountStatus: 'suspended',
              ),
            ),
          ),
        ],
        child: const MaterialApp(home: HomeScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('suspended'), findsOneWidget);
  });

  testWidgets('LocationPickerScreen rejects out-of-range coordinates', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: LocationPickerScreen(initialLat: 16.9891, initialLng: 82.2475),
      ),
    );

    final latField = find.widgetWithText(TextField, '16.989100');
    await tester.enterText(latField, '125.0');
    await tester.tap(find.text('Confirm Pin Location'));
    await tester.pump();

    expect(find.textContaining('valid WGS 84 latitude'), findsOneWidget);
  });

  test('Telugu localization renders Telugu labels', () {
    final te = AppStrings(const Locale('te'));
    expect(te.appTitle, 'క్లీన్ కాకినాడ');
    expect(te.statusLabel('resolved'), 'పరిష్కరించబడింది');
  });

  testWidgets('ReportWasteScreen shows Retry when categories are empty, caches fetched items, and selects category', (tester) async {
    final db = CitizenDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    var returnCategories = false;
    final dio = Dio();
    dio.httpClientAdapter = _StubAdapter((req) async {
      if (req.path.contains('waste_categories')) {
        final payload = returnCategories
            ? '[{"id":"cat-1","code":"HOUSEHOLD_OVERFLOW","name_en":"Household Waste Overflow","name_te":"గృహ వ్యర్థాల ఓవర్‌ఫ్లో","default_priority":"medium","requires_photo":true}]'
            : '[]';
        return ResponseBody.fromString(
          payload,
          200,
          headers: {
            'content-type': ['application/json']
          },
        );
      }
      return ResponseBody.fromString('[]', 200);
    });

    final api = SupabaseApiClient(
      config: const AppConfig(
        supabaseUrl: 'https://example.supabase.co',
        supabasePublishableKey: 'sb_publishable_test_key_12345',
        environment: 'test',
      ),
      tokenStore: _InMemoryTokenStore({
        'kmc_citizen_access_token': 'jwt',
        'kmc_citizen_refresh_token': 'ref',
        'kmc_citizen_user_id': 'cit-1',
        'kmc_citizen_email': 'cit@example.org',
        'kmc_citizen_email_confirmed': 'true',
      }),
      dio: dio,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          citizenDatabaseProvider.overrideWithValue(db),
          supabaseApiProvider.overrideWithValue(api),
          citizenAuthProvider.overrideWith(
            (_) => _FixedAuthNotifier(
              CitizenAuthState(
                status: CitizenAuthStatus.authenticated,
                session: AuthSession(
                  accessToken: 'jwt',
                  refreshToken: 'ref',
                  userId: 'cit-1',
                  email: 'cit@example.org',
                  emailConfirmed: true,
                ),
                accountStatus: 'active',
              ),
            ),
          ),
        ],
        child: const MaterialApp(home: ReportWasteScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Retry'), findsOneWidget);

    returnCategories = true;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(find.text('Retry'), findsNothing);
    final cached = await db.getAllCategories();
    expect(cached.length, 1);
    expect(cached.first.code, 'HOUSEHOLD_OVERFLOW');

    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Household Waste Overflow').last);
    await tester.pumpAndSettle();

    expect(find.text('Household Waste Overflow'), findsOneWidget);
  });

  testWidgets('ReportDetailsScreen distinguishes unconfirmed draft ward from confirmed official boundary', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: ReportDetailsScreen(
            report: {
              'id': 'rep-geo-1',
              'tracking_number': 'KMC-2026-00999',
              'status': 'submitted',
              'priority': 'medium',
              'geography_confirmed': false,
              'out_of_jurisdiction': false,
              'description': 'Roadside waste near canal',
              'wards': {'ward_name_en': 'Ward 1 (Delimitation Register — Pending)'},
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('Unconfirmed / Draft Ward Classification'), findsOneWidget);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: ReportDetailsScreen(
            report: {
              'id': 'rep-geo-2',
              'tracking_number': 'KMC-2026-01000',
              'status': 'submitted',
              'priority': 'medium',
              'geography_confirmed': true,
              'out_of_jurisdiction': false,
              'description': 'Verified zone cleanup',
              'wards': {'ward_name_en': 'Ward 12 Official'},
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('Confirmed Official Boundary'), findsOneWidget);
  });

  test('submitDraft uploads directly to private Storage and submits via create_citizen_report RPC when Edge Functions return 404', () async {
    final db = CitizenDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    final tmpDir = await Directory.systemTemp.createTemp('kmc_cit_fallback_test');
    addTearDown(() => tmpDir.delete(recursive: true));
    final imgFile = File('${tmpDir.path}/waste.jpg');
    await imgFile.writeAsBytes([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4]);

    final requestedPaths = <String>[];
    final dio = Dio();
    dio.httpClientAdapter = _StubAdapter((req) async {
      requestedPaths.add(req.uri.path);
      if (req.uri.path.contains('/functions/v1/')) {
        return ResponseBody.fromString(
          '{"code":"NOT_FOUND","message":"Requested function was not found"}',
          404,
          headers: {
            'content-type': ['application/json']
          },
        );
      }
      if (req.uri.path.startsWith('/storage/v1/object/report-media-private/cit-1/')) {
        return ResponseBody.fromString(
          '{"Key":"report-media-private/cit-1/ok.jpg"}',
          200,
          headers: {
            'content-type': ['application/json']
          },
        );
      }
      if (req.uri.path.endsWith('/rest/v1/rpc/create_citizen_report')) {
        return ResponseBody.fromString(
          '[{"report_id":"rep-rpc-1","tracking_number":"KMC-2026-100042","status":"submitted","ward_id":null,"geography_confirmed":false,"out_of_jurisdiction":true,"is_idempotent_replay":false}]',
          200,
          headers: {
            'content-type': ['application/json']
          },
        );
      }
      return ResponseBody.fromString('[]', 200);
    });

    final api = SupabaseApiClient(
      config: const AppConfig(
        supabaseUrl: 'https://example.supabase.co',
        supabasePublishableKey: 'sb_publishable_test_key_12345',
        environment: 'test',
      ),
      tokenStore: _InMemoryTokenStore({
        'kmc_citizen_access_token': 'jwt',
        'kmc_citizen_refresh_token': 'ref',
        'kmc_citizen_user_id': 'cit-1',
        'kmc_citizen_email': 'cit@example.org',
        'kmc_citizen_email_confirmed': 'true',
      }),
      dio: dio,
    );

    final svc = ReportDraftService(db, api);
    final draft = await svc.saveDraft(
      userId: 'cit-1',
      categoryId: 'cat-1',
      originalLat: 17.03530,
      originalLng: 82.29976,
      currentLat: 17.03530,
      currentLng: 82.29976,
      locationSource: 'manual_pin',
      landmarkText: 'beach',
      description: 'NTR beach',
      photo: ProcessedPhotoResult(
        filePath: imgFile.path,
        mimeType: 'image/jpeg',
        byteSize: 8,
        sha256Hash: 'a' * 64,
      ),
    );

    final res = await svc.submitDraft(draft);
    expect(res['tracking_number'], 'KMC-2026-100042');
    expect(requestedPaths, contains('/functions/v1/request-report-upload-url'));
    expect(
      requestedPaths.any((p) => p.startsWith('/storage/v1/object/report-media-private/cit-1/')),
      isTrue,
    );
    expect(requestedPaths, contains('/functions/v1/submit-citizen-report'));
    expect(requestedPaths, contains('/rest/v1/rpc/create_citizen_report'));
    final pending = await db.getPendingDraftsForUser('cit-1');
    expect(pending, isEmpty);
  });
}
