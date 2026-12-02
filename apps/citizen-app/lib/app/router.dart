import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../core/providers.dart';
import '../data/local/citizen_database.dart';
import '../features/auth/auth_screens.dart';
import '../features/home/home_screen.dart';
import '../features/profile/profile_screens.dart';
import '../features/reporting/report_screens.dart';
import '../features/reports/my_reports_screens.dart';

final citizenRouterProvider = Provider<GoRouter>((ref) {
  final auth = ref.watch(citizenAuthProvider);

  return GoRouter(
    initialLocation: '/splash',
    redirect: (context, state) {
      final loc = state.matchedLocation;
      if (auth.status == CitizenAuthStatus.loading) return null;

      if (auth.status == CitizenAuthStatus.unverifiedEmail) {
        return loc == '/verify-email' ? null : '/verify-email';
      }

      final isAuthenticated = auth.status == CitizenAuthStatus.authenticated ||
          auth.status == CitizenAuthStatus.suspended;

      if (!isAuthenticated) {
        const publicPaths = ['/splash', '/login', '/register'];
        return publicPaths.contains(loc) ? null : '/login';
      }

      if (loc == '/splash' || loc == '/login' || loc == '/register' || loc == '/verify-email') {
        return '/';
      }
      return null;
    },
    routes: [
      GoRoute(path: '/splash', builder: (_, _) => const SplashOnboardingScreen()),
      GoRoute(path: '/login', builder: (_, _) => const LoginScreen()),
      GoRoute(path: '/register', builder: (_, _) => const RegisterScreen()),
      GoRoute(path: '/verify-email', builder: (_, _) => const EmailVerificationScreen()),
      GoRoute(path: '/', builder: (_, _) => const HomeScreen()),
      GoRoute(
        path: '/report',
        builder: (_, state) => ReportWasteScreen(existingDraft: state.extra as DraftReport?),
      ),
      GoRoute(
        path: '/location-picker',
        builder: (_, state) {
          final args = (state.extra as Map<String, dynamic>?) ?? {};
          return LocationPickerScreen(
            initialLat: (args['lat'] as double?) ?? 16.9891,
            initialLng: (args['lng'] as double?) ?? 82.2475,
          );
        },
      ),
      GoRoute(path: '/my-reports', builder: (_, _) => const MyReportsScreen()),
      GoRoute(
        path: '/report-details',
        builder: (_, state) => ReportDetailsScreen(report: state.extra as Map<String, dynamic>),
      ),
      GoRoute(
        path: '/timeline/:id',
        builder: (_, state) => StatusTimelineScreen(reportId: state.pathParameters['id']!),
      ),
      GoRoute(path: '/nearby', builder: (_, _) => const NearbyApprovedScreen()),
      GoRoute(path: '/notifications', builder: (_, _) => const NotificationsScreen()),
      GoRoute(path: '/profile', builder: (_, _) => const ProfileScreen()),
      GoRoute(path: '/privacy', builder: (_, _) => const PrivacySettingsScreen()),
    ],
  );
});
