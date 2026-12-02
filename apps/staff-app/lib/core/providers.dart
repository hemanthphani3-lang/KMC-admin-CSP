import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../data/local/staff_database.dart';
import 'config/app_config.dart';
import 'l10n/staff_strings.dart';
import 'network/staff_api_client.dart';

final staffConfigProvider = Provider<StaffAppConfig>((ref) => StaffAppConfig.fromEnvironment());

final staffDatabaseProvider = Provider<StaffDatabase>((ref) {
  final db = StaffDatabase();
  ref.onDispose(db.close);
  return db;
});

final staffApiProvider = Provider<StaffApiClient>((ref) {
  return StaffApiClient(config: ref.watch(staffConfigProvider));
});

final staffLocaleProvider = StateProvider<Locale>((ref) => const Locale('en'));

final staffStringsProvider = Provider<StaffStrings>((ref) {
  return StaffStrings(ref.watch(staffLocaleProvider));
});

enum StaffAuthStatus {
  loading,
  unconfigured,
  unauthenticated,
  suspended,
  unauthorizedRole,
  authenticated,
}

class StaffAuthState {
  const StaffAuthState({
    required this.status,
    this.session,
    this.fullName,
    this.employeeId,
    this.role,
    this.wardId,
    this.teamId,
    this.errorMessage,
  });

  final StaffAuthStatus status;
  final StaffSession? session;
  final String? fullName;
  final String? employeeId;
  final String? role;
  final String? wardId;
  final String? teamId;
  final String? errorMessage;
}

class StaffAuthController extends StateNotifier<StaffAuthState> {
  StaffAuthController(this._api, this._config)
      : super(
          StaffAuthState(
            status: _config.isConfigured
                ? StaffAuthStatus.loading
                : StaffAuthStatus.unconfigured,
          ),
        ) {
    if (_config.isConfigured) {
      restore();
    }
  }

  final StaffApiClient _api;
  final StaffAppConfig _config;

  Future<void> restore() async {
    if (!_config.isConfigured) {
      state = const StaffAuthState(status: StaffAuthStatus.unconfigured);
      return;
    }
    state = const StaffAuthState(status: StaffAuthStatus.loading);
    final session = await _api.restoreSession();
    if (session == null) {
      state = const StaffAuthState(status: StaffAuthStatus.unauthenticated);
      return;
    }
    await _verifyStaffProfile(session);
  }

  Future<void> _verifyStaffProfile(StaffSession session) async {
    try {
      final res = await _api.fetchStaffProfileAndRole();
      final prof = res['profile'] as Map<String, dynamic>?;
      final roles = (res['roles'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();

      final accountStatus = prof?['account_status'] as String? ?? 'active';
      if (accountStatus == 'suspended' || accountStatus == 'deactivated') {
        state = StaffAuthState(
          status: StaffAuthStatus.suspended,
          session: session,
          fullName: prof?['full_name'] as String?,
          errorMessage: 'Staff account is $accountStatus. Task sync is disabled.',
        );
        return;
      }

      final staffRole = roles.where(
        (r) => r['role'] == 'sanitation_worker' || r['role'] == 'supervisor',
      );
      if (staffRole.isEmpty) {
        state = StaffAuthState(
          status: StaffAuthStatus.unauthorizedRole,
          session: session,
          errorMessage: 'Only active sanitation_worker or supervisor accounts can access Staff Ops.',
        );
        return;
      }

      final primary = staffRole.first;
      state = StaffAuthState(
        status: StaffAuthStatus.authenticated,
        session: session,
        fullName: prof?['full_name'] as String?,
        employeeId: prof?['employee_id'] as String?,
        role: primary['role'] as String?,
        wardId: primary['ward_id'] as String?,
        teamId: primary['team_id'] as String?,
      );
    } on StaffApiError catch (e) {
      if (e.code == 'NETWORK_UNAVAILABLE') {
        state = StaffAuthState(
          status: StaffAuthStatus.authenticated,
          session: session,
        );
      } else {
        state = StaffAuthState(
          status: StaffAuthStatus.unauthenticated,
          errorMessage: e.message,
        );
      }
    }
  }

  Future<void> signIn(String email, String password) async {
    final session = await _api.signIn(email: email, password: password);
    await _verifyStaffProfile(session);
  }

  Future<void> acceptInvitation({
    required String email,
    required String password,
    required String inviteToken,
  }) async {
    final session = await _api.signIn(email: email, password: password);
    await _api.callEdgeFunction('accept-staff-invite', {
      'inviteToken': inviteToken.trim(),
      'preferredLocale': 'en',
    });
    await _verifyStaffProfile(session);
  }

  Future<void> signOut() async {
    await _api.clearSession();
    state = const StaffAuthState(status: StaffAuthStatus.unauthenticated);
  }
}

final staffAuthProvider = StateNotifierProvider<StaffAuthController, StaffAuthState>((ref) {
  return StaffAuthController(
    ref.watch(staffApiProvider),
    ref.watch(staffConfigProvider),
  );
});
