import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'config/app_config.dart';
import 'l10n/app_strings.dart';
import 'network/supabase_api_client.dart';
import '../data/local/citizen_database.dart';

final appConfigProvider = Provider<AppConfig>((ref) => AppConfig.fromEnvironment());

final citizenDatabaseProvider = Provider<CitizenDatabase>((ref) {
  final db = CitizenDatabase();
  ref.onDispose(db.close);
  return db;
});

final supabaseApiProvider = Provider<SupabaseApiClient>((ref) {
  return SupabaseApiClient(config: ref.watch(appConfigProvider));
});

final localeProvider = StateProvider<Locale>((ref) => const Locale('en'));

final appStringsProvider = Provider<AppStrings>((ref) {
  return AppStrings(ref.watch(localeProvider));
});

enum CitizenAuthStatus {
  loading,
  unconfigured,
  unauthenticated,
  unverifiedEmail,
  suspended,
  unauthorizedRole,
  authenticated,
}

class CitizenAuthState {
  const CitizenAuthState({
    required this.status,
    this.session,
    this.fullName,
    this.accountStatus,
    this.errorMessage,
  });

  final CitizenAuthStatus status;
  final AuthSession? session;
  final String? fullName;
  final String? accountStatus;
  final String? errorMessage;
}

class CitizenAuthController extends StateNotifier<CitizenAuthState> {
  CitizenAuthController(this._api, this._config)
      : super(
          CitizenAuthState(
            status: _config.isConfigured
                ? CitizenAuthStatus.loading
                : CitizenAuthStatus.unconfigured,
          ),
        ) {
    if (_config.isConfigured) {
      restore();
    }
  }

  final SupabaseApiClient _api;
  final AppConfig _config;

  Future<void> restore() async {
    if (!_config.isConfigured) {
      state = const CitizenAuthState(status: CitizenAuthStatus.unconfigured);
      return;
    }
    state = const CitizenAuthState(status: CitizenAuthStatus.loading);
    final session = await _api.restoreSession();
    if (session == null) {
      state = const CitizenAuthState(status: CitizenAuthStatus.unauthenticated);
      return;
    }
    if (!session.emailConfirmed) {
      state = CitizenAuthState(
        status: CitizenAuthStatus.unverifiedEmail,
        session: session,
      );
      return;
    }
    await _verifyServerProfile(session);
  }

  Future<void> _verifyServerProfile(AuthSession session) async {
    try {
      final info = await _api.fetchProfileAndRoles();
      final profile = info['profile'] as Map<String, dynamic>?;
      final roles = (info['roles'] as List<dynamic>? ?? []).cast<String>();
      final accountStatus = profile?['account_status'] as String? ?? 'active';

      if (accountStatus == 'suspended' || accountStatus == 'deactivated') {
        state = CitizenAuthState(
          status: CitizenAuthStatus.suspended,
          session: session,
          fullName: profile?['full_name'] as String?,
          accountStatus: accountStatus,
        );
        return;
      }

      if (roles.isNotEmpty && !roles.contains('citizen')) {
        state = CitizenAuthState(
          status: CitizenAuthStatus.unauthorizedRole,
          session: session,
          errorMessage: 'Staff and administrative accounts must use their dedicated portal.',
        );
        return;
      }

      state = CitizenAuthState(
        status: CitizenAuthStatus.authenticated,
        session: session,
        fullName: profile?['full_name'] as String?,
        accountStatus: accountStatus,
      );
    } on ApiFailure catch (e) {
      if (e.code == 'NETWORK_UNAVAILABLE') {
        // Allow offline viewing of cached reports/drafts if previously verified locally
        state = CitizenAuthState(
          status: CitizenAuthStatus.authenticated,
          session: session,
        );
      } else {
        state = CitizenAuthState(
          status: CitizenAuthStatus.unauthenticated,
          errorMessage: e.message,
        );
      }
    }
  }

  Future<void> signIn(String email, String password) async {
    final session = await _api.signIn(email: email, password: password);
    if (!session.emailConfirmed) {
      state = CitizenAuthState(
        status: CitizenAuthStatus.unverifiedEmail,
        session: session,
      );
      return;
    }
    await _verifyServerProfile(session);
  }

  Future<void> signUp({
    required String fullName,
    required String email,
    required String password,
  }) async {
    final res = await _api.signUp(
      fullName: fullName,
      email: email,
      password: password,
    );
    if (!res.emailConfirmed) {
      final session = await _api.restoreSession();
      state = CitizenAuthState(
        status: CitizenAuthStatus.unverifiedEmail,
        session: session ??
            AuthSession(
              accessToken: '',
              refreshToken: '',
              userId: res.userId,
              email: email.trim(),
              emailConfirmed: false,
            ),
      );
    } else {
      await restore();
    }
  }

  Future<void> signOut() async {
    await _api.clearSession();
    state = const CitizenAuthState(status: CitizenAuthStatus.unauthenticated);
  }
}

final citizenAuthProvider =
    StateNotifierProvider<CitizenAuthController, CitizenAuthState>((ref) {
  return CitizenAuthController(
    ref.watch(supabaseApiProvider),
    ref.watch(appConfigProvider),
  );
});
