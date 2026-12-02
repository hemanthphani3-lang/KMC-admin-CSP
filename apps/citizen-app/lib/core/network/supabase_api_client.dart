import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';
import '../config/app_config.dart';

class ApiFailure implements Exception {
  ApiFailure({
    required this.code,
    required this.message,
    this.statusCode,
    this.requestId,
  });

  final String code;
  final String message;
  final int? statusCode;
  final String? requestId;

  @override
  String toString() => '$code: $message';
}

class AuthSession {
  AuthSession({
    required this.accessToken,
    required this.refreshToken,
    required this.userId,
    required this.email,
    required this.emailConfirmed,
  });

  final String accessToken;
  final String refreshToken;
  final String userId;
  final String email;
  final bool emailConfirmed;
}

abstract class TokenStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class SecureTokenStore implements TokenStore {
  const SecureTokenStore([this._storage = const FlutterSecureStorage()]);
  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) => _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

class SupabaseApiClient {
  SupabaseApiClient({
    required this.config,
    TokenStore? tokenStore,
    Dio? dio,
  })  : _storage = tokenStore ?? const SecureTokenStore(),
        _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 20),
              ),
            );

  final AppConfig config;
  final TokenStore _storage;
  final Dio _dio;
  final _uuid = const Uuid();

  static const _kAccessToken = 'kmc_citizen_access_token';
  static const _kRefreshToken = 'kmc_citizen_refresh_token';
  static const _kUserId = 'kmc_citizen_user_id';
  static const _kEmail = 'kmc_citizen_email';
  static const _kEmailConfirmed = 'kmc_citizen_email_confirmed';

  Map<String, String> _baseHeaders({String? accessToken}) => {
        'apikey': config.supabasePublishableKey,
        'Content-Type': 'application/json',
        'x-request-id': _uuid.v4(),
        if (accessToken != null) 'Authorization': 'Bearer $accessToken',
      };

  Future<AuthSession?> restoreSession() async {
    final access = await _storage.read(_kAccessToken);
    final refresh = await _storage.read(_kRefreshToken);
    final uid = await _storage.read(_kUserId);
    final email = await _storage.read(_kEmail);
    final confirmed = await _storage.read(_kEmailConfirmed);
    if (access == null || refresh == null || uid == null || email == null) {
      return null;
    }
    return AuthSession(
      accessToken: access,
      refreshToken: refresh,
      userId: uid,
      email: email,
      emailConfirmed: confirmed == 'true',
    );
  }

  Future<void> _persistSession(AuthSession s) async {
    await _storage.write(_kAccessToken, s.accessToken);
    await _storage.write(_kRefreshToken, s.refreshToken);
    await _storage.write(_kUserId, s.userId);
    await _storage.write(_kEmail, s.email);
    await _storage.write(_kEmailConfirmed, s.emailConfirmed ? 'true' : 'false');
  }

  Future<void> clearSession() async {
    await _storage.delete(_kAccessToken);
    await _storage.delete(_kRefreshToken);
    await _storage.delete(_kUserId);
    await _storage.delete(_kEmail);
    await _storage.delete(_kEmailConfirmed);
  }

  Future<({bool emailConfirmed, String userId})> signUp({
    required String fullName,
    required String email,
    required String password,
  }) async {
    try {
      final resp = await _dio.post<Map<String, dynamic>>(
        '${config.supabaseUrl}/auth/v1/signup',
        options: Options(headers: _baseHeaders()),
        data: {
          'email': email.trim(),
          'password': password,
          'data': {'full_name': fullName.trim()},
        },
      );
      final body = resp.data ?? {};
      final user = (body['user'] as Map<String, dynamic>?) ?? body;
      final uid = user['id'] as String? ?? '';
      final confirmed = user['email_confirmed_at'] != null;
      final accessToken = body['access_token'] as String?;
      final refreshToken = body['refresh_token'] as String?;
      if (accessToken != null && refreshToken != null && uid.isNotEmpty) {
        final session = AuthSession(
          accessToken: accessToken,
          refreshToken: refreshToken,
          userId: uid,
          email: email.trim(),
          emailConfirmed: confirmed,
        );
        await _persistSession(session);
        await callEdgeFunction('register-citizen-profile', {
          'fullName': fullName.trim(),
          'preferredLocale': 'en',
          'acceptedTermsVersion': '2026-12',
          'acceptedPrivacyVersion': '2026-12',
        });
      }
      return (emailConfirmed: confirmed, userId: uid);
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  Future<AuthSession> signIn({
    required String email,
    required String password,
  }) async {
    try {
      final resp = await _dio.post<Map<String, dynamic>>(
        '${config.supabaseUrl}/auth/v1/token?grant_type=password',
        options: Options(headers: _baseHeaders()),
        data: {'email': email.trim(), 'password': password},
      );
      final body = resp.data ?? {};
      final user = (body['user'] as Map<String, dynamic>?) ?? {};
      final session = AuthSession(
        accessToken: body['access_token'] as String,
        refreshToken: body['refresh_token'] as String,
        userId: user['id'] as String,
        email: (user['email'] as String?) ?? email.trim(),
        emailConfirmed: user['email_confirmed_at'] != null,
      );
      await _persistSession(session);
      return session;
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  Future<void> resendVerificationEmail(String email) async {
    try {
      await _dio.post(
        '${config.supabaseUrl}/auth/v1/resend',
        options: Options(headers: _baseHeaders()),
        data: {'type': 'signup', 'email': email.trim()},
      );
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  Future<void> resetPassword(String email) async {
    try {
      await _dio.post(
        '${config.supabaseUrl}/auth/v1/recover',
        options: Options(headers: _baseHeaders()),
        data: {'email': email.trim()},
      );
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  Future<void> requestEmailChange(String newEmail) async {
    final session = await restoreSession();
    if (session == null) throw ApiFailure(code: 'UNAUTHENTICATED', message: 'Sign in required');
    try {
      await _dio.put(
        '${config.supabaseUrl}/auth/v1/user',
        options: Options(headers: _baseHeaders(accessToken: session.accessToken)),
        data: {'email': newEmail.trim()},
      );
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  Future<Map<String, dynamic>> fetchProfileAndRoles() async {
    final session = await restoreSession();
    if (session == null) throw ApiFailure(code: 'UNAUTHENTICATED', message: 'Sign in required');
    try {
      final profResp = await _dio.get<List<dynamic>>(
        '${config.supabaseUrl}/rest/v1/profiles?id=eq.${session.userId}&select=id,full_name,email,account_status,preferred_locale',
        options: Options(headers: _baseHeaders(accessToken: session.accessToken)),
      );
      final roleResp = await _dio.get<List<dynamic>>(
        '${config.supabaseUrl}/rest/v1/user_roles?user_id=eq.${session.userId}&is_active=eq.true&select=role',
        options: Options(headers: _baseHeaders(accessToken: session.accessToken)),
      );
      final profiles = profResp.data ?? [];
      final roles = roleResp.data ?? [];
      return {
        'profile': profiles.isNotEmpty ? profiles.first : null,
        'roles': roles.map((r) => (r as Map<String, dynamic>)['role']).toList(),
      };
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  Future<List<Map<String, dynamic>>> fetchCategories() async {
    final session = await restoreSession();
    try {
      final resp = await _dio.get<List<dynamic>>(
        '${config.supabaseUrl}/rest/v1/waste_categories?is_active=eq.true&order=sort_order.asc&select=id,code,name_en,name_te,default_priority,requires_photo',
        options: Options(headers: _baseHeaders(accessToken: session?.accessToken)),
      );
      return (resp.data ?? []).cast<Map<String, dynamic>>();
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  Future<List<Map<String, dynamic>>> fetchMyReports() async {
    final session = await restoreSession();
    if (session == null) throw ApiFailure(code: 'UNAUTHENTICATED', message: 'Sign in required');
    try {
      final resp = await _dio.get<List<dynamic>>(
        '${config.supabaseUrl}/rest/v1/waste_reports?reporter_id=eq.${session.userId}&soft_deleted_at=is.null&order=submitted_at.desc&select=id,tracking_number,category_id,status,priority,description,landmark_text,location_source,location_accuracy_m,geography_confirmed,out_of_jurisdiction,reopen_count,submitted_at,resolved_at,version,waste_categories(name_en,name_te),wards(ward_code,ward_name_en)',
        options: Options(headers: _baseHeaders(accessToken: session.accessToken)),
      );
      return (resp.data ?? []).cast<Map<String, dynamic>>();
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  Future<List<Map<String, dynamic>>> fetchReportTimeline(String reportId) async {
    final session = await restoreSession();
    if (session == null) throw ApiFailure(code: 'UNAUTHENTICATED', message: 'Sign in required');
    try {
      final resp = await _dio.get<List<dynamic>>(
        '${config.supabaseUrl}/rest/v1/report_status_history?report_id=eq.$reportId&order=created_at.asc&select=id,from_status,to_status,actor_role,reason_text,report_version,created_at',
        options: Options(headers: _baseHeaders(accessToken: session.accessToken)),
      );
      return (resp.data ?? []).cast<Map<String, dynamic>>();
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  Future<List<Map<String, dynamic>>> fetchNotifications() async {
    final session = await restoreSession();
    if (session == null) throw ApiFailure(code: 'UNAUTHENTICATED', message: 'Sign in required');
    try {
      final resp = await _dio.get<List<dynamic>>(
        '${config.supabaseUrl}/rest/v1/notifications?recipient_id=eq.${session.userId}&order=created_at.desc&limit=50',
        options: Options(headers: _baseHeaders(accessToken: session.accessToken)),
      );
      return (resp.data ?? []).cast<Map<String, dynamic>>();
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  Future<List<Map<String, dynamic>>> fetchNearbyApprovedReports({
    required double lat,
    required double lng,
    double radiusMeters = 2000,
  }) async {
    final session = await restoreSession();
    try {
      final resp = await _dio.post<List<dynamic>>(
        '${config.supabaseUrl}/rest/v1/rpc/get_public_nearby_approved_reports',
        options: Options(headers: _baseHeaders(accessToken: session?.accessToken)),
        data: {'p_lat': lat, 'p_lng': lng, 'p_radius_m': radiusMeters},
      );
      return (resp.data ?? []).cast<Map<String, dynamic>>();
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  bool _isEdgeFunctionNotFound(ApiFailure f) =>
      f.statusCode == 404 ||
      f.code == 'NOT_FOUND' ||
      f.message.toLowerCase().contains('requested function was not found');

  String _extForMime(String mimeType) {
    switch (mimeType) {
      case 'image/png':
        return 'png';
      case 'image/webp':
        return 'webp';
      default:
        return 'jpg';
    }
  }

  Future<String> uploadReportPhoto({
    required String draftReportId,
    required File file,
    required String mimeType,
    required int byteSize,
    required String sha256Hash,
  }) async {
    final session = await restoreSession();
    if (session == null) {
      throw ApiFailure(code: 'UNAUTHENTICATED', message: 'Authentication required.');
    }
    try {
      final uploadMeta = await callEdgeFunction('request-report-upload-url', {
        'draftReportId': draftReportId,
        'mimeType': mimeType,
        'byteSize': byteSize,
        'sha256Hash': sha256Hash,
      });
      final signedUrl = uploadMeta['signed_url'] as String;
      final storagePath = uploadMeta['storage_path'] as String;
      await uploadToSignedUrl(
        signedUrl: signedUrl,
        file: file,
        mimeType: mimeType,
      );
      return storagePath;
    } on ApiFailure catch (e) {
      if (!_isEdgeFunctionNotFound(e)) rethrow;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty || bytes.length > 5 * 1024 * 1024) {
        throw ApiFailure(
          code: 'EXCESSIVE_IMAGE_SIZE',
          message: 'Photo exceeds maximum 5 MB limit.',
        );
      }
      final storagePath = '${session.userId}/$draftReportId/${_uuid.v4()}.${_extForMime(mimeType)}';
      try {
        await _dio.post<dynamic>(
          '${config.supabaseUrl}/storage/v1/object/report-media-private/$storagePath',
          data: Stream.fromIterable([bytes]),
          options: Options(
            headers: {
              'apikey': config.supabasePublishableKey,
              'Authorization': 'Bearer ${session.accessToken}',
              'x-request-id': _uuid.v4(),
              'x-upsert': 'false',
              HttpHeaders.contentTypeHeader: mimeType,
              HttpHeaders.contentLengthHeader: bytes.length,
            },
          ),
        );
        return storagePath;
      } on DioException catch (dioErr) {
        throw _mapError(dioErr);
      }
    }
  }

  Future<Map<String, dynamic>> callEdgeFunction(
    String name,
    Map<String, dynamic> payload,
  ) async {
    final session = await restoreSession();
    if (session == null) {
      throw ApiFailure(code: 'UNAUTHENTICATED', message: 'Authentication required.');
    }
    try {
      final resp = await _dio.post<Map<String, dynamic>>(
        '${config.supabaseUrl}/functions/v1/$name',
        options: Options(headers: _baseHeaders(accessToken: session.accessToken)),
        data: payload,
      );
      return resp.data ?? {};
    } on DioException catch (e) {
      final mapped = _mapError(e);
      if (_isEdgeFunctionNotFound(mapped)) {
        return _callEdgeFallback(name, payload, session);
      }
      throw mapped;
    }
  }

  Future<Map<String, dynamic>> _callEdgeFallback(
    String name,
    Map<String, dynamic> payload,
    AuthSession session,
  ) async {
    final headers = _baseHeaders(accessToken: session.accessToken);
    try {
      if (name == 'submit-citizen-report') {
        final orig = (payload['originalLocation'] as Map<String, dynamic>?) ?? const {};
        final curr = (payload['currentLocation'] as Map<String, dynamic>?) ?? const {};
        final resp = await _dio.post<dynamic>(
          '${config.supabaseUrl}/rest/v1/rpc/create_citizen_report',
          options: Options(headers: headers),
          data: {
            'p_idempotency_key': payload['idempotencyKey'],
            'p_category_id': payload['categoryId'],
            'p_description': payload['description'],
            'p_landmark_text': payload['landmarkText'],
            'p_orig_lat': orig['latitude'],
            'p_orig_lng': orig['longitude'],
            'p_curr_lat': curr['latitude'],
            'p_curr_lng': curr['longitude'],
            'p_location_accuracy_m': payload['locationAccuracyM'],
            'p_location_source': payload['locationSource'],
            'p_media': payload['mediaPaths'] ?? const <dynamic>[],
          },
        );
        final rows = resp.data;
        if (rows is List && rows.isNotEmpty && rows.first is Map<String, dynamic>) {
          return rows.first as Map<String, dynamic>;
        }
        if (rows is Map<String, dynamic>) return rows;
        throw ApiFailure(code: 'INTERNAL_ERROR', message: 'Failed to create waste report.');
      }

      if (name == 'reopen-citizen-report') {
        final resp = await _dio.post<dynamic>(
          '${config.supabaseUrl}/rest/v1/rpc/transition_waste_report',
          options: Options(headers: headers),
          data: {
            'p_report_id': payload['reportId'],
            'p_to_status': 'reopened',
            'p_expected_version': payload['expectedVersion'],
            'p_reason_code': 'CITIZEN_OR_OFFICER_REOPEN',
            'p_reason_text': payload['reasonText'],
          },
        );
        final rows = resp.data;
        final row = rows is List && rows.isNotEmpty ? rows.first : rows;
        return {'transition': row};
      }

      if (name == 'update-citizen-report-pin') {
        final loc = (payload['newLocation'] as Map<String, dynamic>?) ?? const {};
        final resp = await _dio.post<dynamic>(
          '${config.supabaseUrl}/rest/v1/rpc/update_citizen_report_location',
          options: Options(headers: headers),
          data: {
            'p_report_id': payload['reportId'],
            'p_expected_version': payload['expectedVersion'],
            'p_lat': loc['latitude'],
            'p_lng': loc['longitude'],
            'p_accuracy_m': payload['accuracyM'],
            'p_location_source': 'manual_pin',
            'p_change_reason': payload['reason'] ?? 'Citizen pin adjustment',
          },
        );
        final rows = resp.data;
        return (rows is List && rows.isNotEmpty && rows.first is Map<String, dynamic>)
            ? rows.first as Map<String, dynamic>
            : <String, dynamic>{};
      }

      if (name == 'submit-data-subject-request') {
        await _dio.post<dynamic>(
          '${config.supabaseUrl}/rest/v1/data_subject_requests',
          options: Options(headers: headers),
          data: {
            'user_id': session.userId,
            'request_type': payload['requestType'],
            'reason': payload['reason'],
          },
        );
        return {'ok': true};
      }

      if (name == 'register-citizen-profile') {
        await _dio.patch<dynamic>(
          '${config.supabaseUrl}/rest/v1/profiles?id=eq.${session.userId}',
          options: Options(headers: headers),
          data: {'preferred_locale': payload['preferredLocale'] ?? 'en'},
        );
        final nowIso = DateTime.now().toUtc().toIso8601String();
        try {
          await _dio.post<dynamic>(
            '${config.supabaseUrl}/rest/v1/consent_records',
            options: Options(headers: headers),
            data: [
              {
                'user_id': session.userId,
                'consent_type': 'terms_of_service',
                'policy_version': payload['acceptedTermsVersion'] ?? '2026-12',
                'granted': true,
                'granted_at': nowIso,
              },
              {
                'user_id': session.userId,
                'consent_type': 'privacy_notice',
                'policy_version': payload['acceptedPrivacyVersion'] ?? '2026-12',
                'granted': true,
                'granted_at': nowIso,
              },
            ],
          );
        } catch (_) {
          // Database signup trigger already initialized citizen profile and role.
        }
        return {'ok': true};
      }
    } on DioException catch (e) {
      throw _mapError(e);
    }

    throw ApiFailure(
      code: 'NOT_FOUND',
      message: 'Requested function ($name) is not deployed and has no RPC fallback.',
      statusCode: 404,
    );
  }

  Future<void> uploadToSignedUrl({
    required String signedUrl,
    required File file,
    required String mimeType,
  }) async {
    try {
      final bytes = await file.readAsBytes();
      await _dio.put<dynamic>(
        signedUrl,
        data: Stream.fromIterable([bytes]),
        options: Options(
          headers: {
            HttpHeaders.contentTypeHeader: mimeType,
            HttpHeaders.contentLengthHeader: bytes.length,
          },
        ),
      );
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  ApiFailure _mapError(DioException e) {
    final data = e.response?.data;
    if (data is Map<String, dynamic>) {
      final errObj = data['error'];
      if (errObj is Map<String, dynamic>) {
        return ApiFailure(
          code: (errObj['code'] as String?) ?? 'API_ERROR',
          message: (errObj['message'] as String?) ?? 'Request failed',
          statusCode: e.response?.statusCode,
          requestId: errObj['request_id'] as String?,
        );
      }
      final msg = data['msg'] ?? data['error_description'] ?? data['message'];
      if (msg is String) {
        return ApiFailure(
          code: (data['code'] as String?) ?? 'AUTH_OR_REST_ERROR',
          message: msg,
          statusCode: e.response?.statusCode,
        );
      }
    }
    if (e.type == DioExceptionType.connectionError ||
        e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout) {
      return ApiFailure(
        code: 'NETWORK_UNAVAILABLE',
        message: 'Network unavailable. Your draft remains safely saved on device.',
      );
    }
    return ApiFailure(
      code: 'NETWORK_ERROR',
      message: e.message ?? 'Unexpected network error.',
      statusCode: e.response?.statusCode,
    );
  }
}
