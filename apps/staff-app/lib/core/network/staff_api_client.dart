import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';
import '../config/app_config.dart';

class StaffApiError implements Exception {
  StaffApiError({
    required this.code,
    required this.message,
    this.statusCode,
    this.isPermanentRejection = false,
  });

  final String code;
  final String message;
  final int? statusCode;
  final bool isPermanentRejection;

  @override
  String toString() => '$code: $message';
}

class StaffSession {
  StaffSession({
    required this.accessToken,
    required this.refreshToken,
    required this.userId,
    required this.email,
  });

  final String accessToken;
  final String refreshToken;
  final String userId;
  final String email;
}

abstract class StaffTokenStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class SecureStaffTokenStore implements StaffTokenStore {
  const SecureStaffTokenStore([this._storage = const FlutterSecureStorage()]);
  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) => _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

class StaffApiClient {
  StaffApiClient({
    required this.config,
    StaffTokenStore? tokenStore,
    Dio? dio,
  })  : _store = tokenStore ?? const SecureStaffTokenStore(),
        _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 25),
              ),
            );

  final StaffAppConfig config;
  final StaffTokenStore _store;
  final Dio _dio;
  final _uuid = const Uuid();

  static const _kAccess = 'kmc_staff_access_token';
  static const _kRefresh = 'kmc_staff_refresh_token';
  static const _kUid = 'kmc_staff_user_id';
  static const _kEmail = 'kmc_staff_email';
  static const _kDeviceInstallId = 'kmc_staff_device_install_id';

  Map<String, String> _headers({String? accessToken}) => {
        'apikey': config.supabasePublishableKey,
        'Content-Type': 'application/json',
        'x-request-id': _uuid.v4(),
        if (accessToken != null) 'Authorization': 'Bearer $accessToken',
      };

  Future<String> getOrCreateDeviceInstallId() async {
    final existing = await _store.read(_kDeviceInstallId);
    if (existing != null && existing.isNotEmpty) return existing;
    final created = 'android-${_uuid.v4()}';
    await _store.write(_kDeviceInstallId, created);
    return created;
  }

  Future<StaffSession?> restoreSession() async {
    final access = await _store.read(_kAccess);
    final refresh = await _store.read(_kRefresh);
    final uid = await _store.read(_kUid);
    final email = await _store.read(_kEmail);
    if (access == null || refresh == null || uid == null || email == null) {
      return null;
    }
    return StaffSession(
      accessToken: access,
      refreshToken: refresh,
      userId: uid,
      email: email,
    );
  }

  Future<void> clearSession() async {
    await _store.delete(_kAccess);
    await _store.delete(_kRefresh);
    await _store.delete(_kUid);
    await _store.delete(_kEmail);
  }

  Future<StaffSession> signIn({
    required String email,
    required String password,
  }) async {
    try {
      final resp = await _dio.post<Map<String, dynamic>>(
        '${config.supabaseUrl}/auth/v1/token?grant_type=password',
        options: Options(headers: _headers()),
        data: {'email': email.trim(), 'password': password},
      );
      final body = resp.data ?? {};
      final user = (body['user'] as Map<String, dynamic>?) ?? {};
      final session = StaffSession(
        accessToken: body['access_token'] as String,
        refreshToken: body['refresh_token'] as String,
        userId: user['id'] as String,
        email: (user['email'] as String?) ?? email.trim(),
      );
      await _store.write(_kAccess, session.accessToken);
      await _store.write(_kRefresh, session.refreshToken);
      await _store.write(_kUid, session.userId);
      await _store.write(_kEmail, session.email);
      return session;
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  Future<Map<String, dynamic>> fetchStaffProfileAndRole() async {
    final session = await restoreSession();
    if (session == null) {
      throw StaffApiError(code: 'UNAUTHENTICATED', message: 'Login required');
    }
    try {
      final prof = await _dio.get<List<dynamic>>(
        '${config.supabaseUrl}/rest/v1/profiles?id=eq.${session.userId}&select=id,full_name,email,employee_id,account_status',
        options: Options(headers: _headers(accessToken: session.accessToken)),
      );
      final roles = await _dio.get<List<dynamic>>(
        '${config.supabaseUrl}/rest/v1/user_roles?user_id=eq.${session.userId}&is_active=eq.true&revoked_at=is.null&select=role,ward_id,team_id',
        options: Options(headers: _headers(accessToken: session.accessToken)),
      );
      final profRows = prof.data ?? [];
      final roleRows = (roles.data ?? []).cast<Map<String, dynamic>>();
      return {
        'profile': profRows.isNotEmpty ? profRows.first : null,
        'roles': roleRows,
      };
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  Future<List<Map<String, dynamic>>> fetchAssignedTasks() async {
    final session = await restoreSession();
    if (session == null) {
      throw StaffApiError(code: 'UNAUTHENTICATED', message: 'Login required');
    }
    try {
      final rpcResp = await _dio.post<List<dynamic>>(
        '${config.supabaseUrl}/rest/v1/rpc/get_staff_assigned_tasks',
        options: Options(headers: _headers(accessToken: session.accessToken)),
        data: const <String, dynamic>{},
      );
      return (rpcResp.data ?? []).cast<Map<String, dynamic>>();
    } on DioException catch (rpcErr) {
      if (rpcErr.response?.statusCode != 404) {
        throw _mapError(rpcErr);
      }
      // Fallback if migration 0013 RPC is not yet deployed: use explicit !report_id FK hint.
      try {
        final resp = await _dio.get<List<dynamic>>(
          '${config.supabaseUrl}/rest/v1/assignments?is_current=eq.true&order=created_at.desc&select=id,report_id,team_id,assigned_worker_id,supervisor_id,status,priority,instructions,due_at,version,waste_reports!report_id(tracking_number,status,description,landmark_text,current_location,location_accuracy_m,ward_id,rework_count,version,wards(ward_code,ward_name_en),waste_categories(name_en)),task_checklists(id,step_code,step_label_en,step_label_te,is_required,is_completed,notes)',
          options: Options(headers: _headers(accessToken: session.accessToken)),
        );
        return (resp.data ?? []).cast<Map<String, dynamic>>();
      } on DioException catch (e) {
        throw _mapError(e);
      }
    }
  }

  Future<List<Map<String, dynamic>>> fetchAssignmentHistory() async {
    final session = await restoreSession();
    if (session == null) {
      throw StaffApiError(code: 'UNAUTHENTICATED', message: 'Login required');
    }
    try {
      final resp = await _dio.get<List<dynamic>>(
        '${config.supabaseUrl}/rest/v1/assignments?is_current=eq.false&order=updated_at.desc&limit=50&select=id,report_id,status,priority,revoked_reason,submitted_at,updated_at,waste_reports!report_id(tracking_number)',
        options: Options(headers: _headers(accessToken: session.accessToken)),
      );
      return (resp.data ?? []).cast<Map<String, dynamic>>();
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  Future<List<Map<String, dynamic>>> fetchCleanupVerifications() async {
    final session = await restoreSession();
    if (session == null) {
      throw StaffApiError(code: 'UNAUTHENTICATED', message: 'Login required');
    }
    try {
      final resp = await _dio.get<List<dynamic>>(
        '${config.supabaseUrl}/rest/v1/cleanup_verifications?order=submitted_at.desc&limit=30&select=id,report_id,decision,decision_reason,submitted_at,verified_at,waste_reports!report_id(tracking_number)',
        options: Options(headers: _headers(accessToken: session.accessToken)),
      );
      return (resp.data ?? []).cast<Map<String, dynamic>>();
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  Future<List<Map<String, dynamic>>> fetchNotifications() async {
    final session = await restoreSession();
    if (session == null) {
      throw StaffApiError(code: 'UNAUTHENTICATED', message: 'Login required');
    }
    try {
      final resp = await _dio.get<List<dynamic>>(
        '${config.supabaseUrl}/rest/v1/notifications?recipient_id=eq.${session.userId}&order=created_at.desc&limit=50',
        options: Options(headers: _headers(accessToken: session.accessToken)),
      );
      return (resp.data ?? []).cast<Map<String, dynamic>>();
    } on DioException catch (e) {
      throw _mapError(e);
    }
  }

  bool _isEdgeFunctionNotFound(StaffApiError e) =>
      e.statusCode == 404 ||
      e.code == 'NOT_FOUND' ||
      e.message.toLowerCase().contains('requested function was not found');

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

  Future<String> uploadEvidencePhoto({
    required String assignmentId,
    required String evidencePhase,
    required File file,
    required String mimeType,
    required int byteSize,
    required String sha256Hash,
  }) async {
    final session = await restoreSession();
    if (session == null) {
      throw StaffApiError(code: 'UNAUTHENTICATED', message: 'Authentication required.');
    }
    try {
      final urlRes = await callEdgeFunction('request-evidence-upload-url', {
        'assignmentId': assignmentId,
        'evidencePhase': evidencePhase,
        'mimeType': mimeType,
        'byteSize': byteSize,
        'sha256Hash': sha256Hash,
      });
      final remotePath = urlRes['storage_path'] as String;
      await uploadToSignedUrl(
        signedUrl: urlRes['signed_url'] as String,
        file: file,
        mimeType: mimeType,
      );
      return remotePath;
    } on StaffApiError catch (e) {
      if (!_isEdgeFunctionNotFound(e)) rethrow;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty || bytes.length > 5 * 1024 * 1024) {
        throw StaffApiError(
          code: 'VALIDATION_ERROR',
          message: 'Evidence photo exceeds 5 MB limit.',
          isPermanentRejection: true,
        );
      }
      final storagePath =
          '${session.userId}/$assignmentId/${evidencePhase}_${_uuid.v4()}.${_extForMime(mimeType)}';
      try {
        await _dio.post<dynamic>(
          '${config.supabaseUrl}/storage/v1/object/task-evidence-private/$storagePath',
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
      throw StaffApiError(code: 'UNAUTHENTICATED', message: 'Authentication required.');
    }
    try {
      final resp = await _dio.post<Map<String, dynamic>>(
        '${config.supabaseUrl}/functions/v1/$name',
        options: Options(headers: _headers(accessToken: session.accessToken)),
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
    StaffSession session,
  ) async {
    if (name == 'sync-staff-operation') {
      try {
        final resp = await _dio.post<dynamic>(
          '${config.supabaseUrl}/rest/v1/rpc/sync_staff_operation_tx',
          options: Options(headers: _headers(accessToken: session.accessToken)),
          data: {
            'p_client_operation_id': payload['clientOperationId'],
            'p_device_installation_id': payload['deviceInstallationId'],
            'p_operation_type': payload['operationType'],
            'p_assignment_id': payload['assignmentId'],
            'p_report_id': payload['reportId'],
            'p_expected_assignment_version': payload['expectedAssignmentVersion'],
            'p_client_timestamp': payload['clientTimestamp'],
            'p_notes': payload['notes'],
            'p_checklist_updates': payload['checklistUpdates'] ?? const <dynamic>[],
            'p_evidence_items': payload['evidenceItems'] ?? const <dynamic>[],
          },
        );
        final rows = resp.data;
        final result = (rows is List && rows.isNotEmpty && rows.first is Map<String, dynamic>)
            ? rows.first as Map<String, dynamic>
            : (rows is Map<String, dynamic> ? rows : null);
        if (result == null) {
          throw StaffApiError(code: 'VALIDATION_ERROR', message: 'Sync failed.');
        }
        if (result['sync_status'] == 'rejected_stale_assignment') {
          throw StaffApiError(
            code: 'STALE_ASSIGNMENT',
            message: (result['server_message'] as String?) ?? 'Assignment was revoked or reassigned.',
            statusCode: 409,
            isPermanentRejection: true,
          );
        }
        if (result['sync_status'] == 'rejected_conflict') {
          throw StaffApiError(
            code: 'VERSION_CONFLICT',
            message: (result['server_message'] as String?) ?? 'Assignment version conflict.',
            statusCode: 409,
            isPermanentRejection: true,
          );
        }
        return result;
      } on DioException catch (e) {
        throw _mapError(e);
      }
    }

    throw StaffApiError(
      code: 'NOT_FOUND',
      message: 'Requested function ($name) is not deployed on Supabase yet.',
      statusCode: 404,
      isPermanentRejection: false,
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

  StaffApiError _mapError(DioException e) {
    final data = e.response?.data;
    if (data is Map<String, dynamic>) {
      final errObj = data['error'];
      if (errObj is Map<String, dynamic>) {
        final code = (errObj['code'] as String?) ?? 'API_ERROR';
        final permanent = code == 'STALE_ASSIGNMENT' ||
            code == 'VERSION_CONFLICT' ||
            code == 'ACCOUNT_SUSPENDED' ||
            code == 'FORBIDDEN_ROLE' ||
            code == 'VALIDATION_ERROR';
        return StaffApiError(
          code: code,
          message: (errObj['message'] as String?) ?? 'Request failed',
          statusCode: e.response?.statusCode,
          isPermanentRejection: permanent,
        );
      }
      final msg = data['msg'] ?? data['error_description'] ?? data['message'];
      if (msg is String) {
        final code = (data['code'] as String?) ?? 'AUTH_OR_REST_ERROR';
        return StaffApiError(
          code: code,
          message: msg,
          statusCode: e.response?.statusCode,
          isPermanentRejection:
              e.response?.statusCode != 404 && (e.response?.statusCode ?? 500) < 500,
        );
      }
    }
    if (e.type == DioExceptionType.connectionError ||
        e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout) {
      return StaffApiError(
        code: 'NETWORK_UNAVAILABLE',
        message: 'Network unavailable. Action remains queued safely offline.',
      );
    }
    return StaffApiError(
      code: 'NETWORK_ERROR',
      message: e.message ?? 'Unexpected network error',
      statusCode: e.response?.statusCode,
    );
  }
}
