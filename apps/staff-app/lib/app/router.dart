import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../core/providers.dart';
import '../data/local/staff_database.dart';
import '../features/auth/staff_login_screen.dart';
import '../features/execution/staff_execution_screens.dart';
import '../features/sync/staff_sync_and_history_screens.dart';
import '../features/tasks/staff_task_screens.dart';

final staffRouterProvider = Provider<GoRouter>((ref) {
  final auth = ref.watch(staffAuthProvider);

  return GoRouter(
    initialLocation: '/login',
    redirect: (_, state) {
      final loc = state.matchedLocation;
      if (auth.status == StaffAuthStatus.loading) return null;
      final allowed =
          auth.status == StaffAuthStatus.authenticated || auth.status == StaffAuthStatus.suspended;
      if (!allowed) {
        return loc == '/login' ? null : '/login';
      }
      if (loc == '/login') return '/';
      return null;
    },
    routes: [
      GoRoute(path: '/login', builder: (_, _) => const StaffLoginScreen()),
      GoRoute(path: '/', builder: (_, _) => const AssignedTasksScreen()),
      GoRoute(
        path: '/task-details',
        builder: (_, state) => TaskDetailsScreen(task: state.extra as CachedAssignment),
      ),
      GoRoute(
        path: '/task-map',
        builder: (_, state) => TaskMapScreen(task: state.extra as CachedAssignment),
      ),
      GoRoute(
        path: '/checklist',
        builder: (_, state) => TaskChecklistScreen(task: state.extra as CachedAssignment),
      ),
      GoRoute(
        path: '/evidence',
        builder: (_, state) => EvidenceCaptureScreen(task: state.extra as CachedAssignment),
      ),
      GoRoute(
        path: '/complete-task',
        builder: (_, state) => CompletionSubmitScreen(task: state.extra as CachedAssignment),
      ),
      GoRoute(path: '/pending-sync', builder: (_, _) => const PendingSyncScreen()),
      GoRoute(path: '/verification-status', builder: (_, _) => const VerificationStatusScreen()),
      GoRoute(path: '/history', builder: (_, _) => const TaskHistoryScreen()),
      GoRoute(path: '/notifications', builder: (_, _) => const StaffNotificationsScreen()),
      GoRoute(path: '/profile', builder: (_, _) => const StaffProfileScreen()),
    ],
  );
});
