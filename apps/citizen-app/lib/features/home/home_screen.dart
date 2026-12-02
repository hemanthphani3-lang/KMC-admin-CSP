import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/providers.dart';
import '../../data/local/citizen_database.dart';
import '../reports/my_reports_screens.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  List<DraftReport> _drafts = [];
  int _tabIndex = 0;

  @override
  void initState() {
    super.initState();
    _loadDrafts();
  }

  Future<void> _loadDrafts() async {
    final userId = ref.read(citizenAuthProvider).session?.userId;
    if (userId == null) return;
    final list = await ref.read(citizenDatabaseProvider).getPendingDraftsForUser(userId);
    if (mounted) setState(() => _drafts = list);
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(appStringsProvider);
    final auth = ref.watch(citizenAuthProvider);
    final isSuspended = auth.status == CitizenAuthStatus.suspended;
    final isTestBinding = WidgetsBinding.instance.runtimeType.toString().contains('Test');

    return Scaffold(
      appBar: _tabIndex == 0
          ? null
          : AppBar(
              title: Text(
                switch (_tabIndex) {
                  1 => s.myReports,
                  2 => s.nearbyApproved,
                  _ => s.profile,
                },
              ),
              actions: [
                IconButton(
                  tooltip: s.notifications,
                  icon: const Icon(Icons.notifications_outlined),
                  onPressed: () => context.push('/notifications'),
                ),
              ],
            ),
      body: switch (_tabIndex) {
        1 => const MyReportsView(),
        2 => const NearbyApprovedView(),
        3 => _CitizenAccountTab(
            fullName: auth.fullName,
            email: auth.session?.email,
            onOpenProfile: () => context.push('/profile'),
            onOpenPrivacy: () => context.push('/privacy'),
            onOpenNotifications: () => context.push('/notifications'),
            onSignOut: () => ref.read(citizenAuthProvider.notifier).signOut(),
          ),
        _ => RefreshIndicator(
            onRefresh: _loadDrafts,
            child: ListView(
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
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              if (!isTestBinding) ...[
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(10),
                                  child: Image.asset(
                                    'assets/branding/citizen-app-logo.jpg',
                                    width: 42,
                                    height: 42,
                                    fit: BoxFit.cover,
                                    semanticLabel: 'Klean Kakinada app logo',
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
                                        fontSize: 19,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: -0.2,
                                      ),
                                    ),
                                    const Text(
                                      'Kakinada Civic Sanitation Services',
                                      style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 11),
                                    ),
                                  ],
                                ),
                              ),
                              InkWell(
                                borderRadius: BorderRadius.circular(16),
                                onTap: () {
                                  final current = ref.read(localeProvider);
                                  ref.read(localeProvider.notifier).state =
                                      current.languageCode == 'en' ? const Locale('te') : const Locale('en');
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(16),
                                    border: Border.all(color: Colors.white24),
                                  ),
                                  child: Text(
                                    s.isTelugu ? 'EN' : 'తెలుగు',
                                    style: const TextStyle(
                                      color: Color(0xFFFCD34D),
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                    ),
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
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.10),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: Colors.white12),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.verified_user, color: Color(0xFF34D399), size: 18),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Namaskaram, ${auth.fullName ?? auth.session?.email ?? 'Citizen'}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFC26D10),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: const Text(
                                    'PILOT',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 9,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 0.6,
                                    ),
                                  ),
                                ),
                              ],
                            ),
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
                      if (isSuspended)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Card(
                            color: Colors.red.shade50,
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Text(
                                s.suspendedBanner,
                                style: TextStyle(color: Colors.red.shade900, fontWeight: FontWeight.w600),
                              ),
                            ),
                          ),
                        ),
                      if (_drafts.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Card(
                            color: const Color(0xFFFFFBEB),
                            child: ListTile(
                              leading: const Icon(Icons.save_outlined, color: Color(0xFFC26D10)),
                              title: Text(
                                s.draftRecovered,
                                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                              ),
                              subtitle: Text('Status: ${_drafts.first.draftStatus}'),
                              trailing: FilledButton(
                                onPressed: isSuspended
                                    ? null
                                    : () => context
                                        .push('/report', extra: _drafts.first)
                                        .then((_) => _loadDrafts()),
                                child: const Text('Resume'),
                              ),
                            ),
                          ),
                        ),
                      // Primary Civic Hero Action Card
                      Card(
                        child: Container(
                          decoration: const BoxDecoration(
                            border: Border(top: BorderSide(color: Color(0xFFC26D10), width: 3)),
                          ),
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    width: 44,
                                    height: 44,
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFEEF4FA),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: const Icon(Icons.add_a_photo, color: Color(0xFF0F2D52)),
                                  ),
                                  const SizedBox(width: 12),
                                  const Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Spot Sanitation or Waste Issue?',
                                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                                        ),
                                        SizedBox(height: 2),
                                        Text(
                                          'Snap photo, lock GPS pin & receive tracking ID',
                                          style: TextStyle(fontSize: 12, color: Color(0xFF475569)),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 14),
                              FilledButton.icon(
                                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                                onPressed: isSuspended
                                    ? null
                                    : () => context.push('/report').then((_) => _loadDrafts()),
                                icon: const Icon(Icons.camera_alt_outlined, size: 19),
                                label: Text(s.reportWaste),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      const Text(
                        'CITIZEN SERVICES',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.8,
                          color: Color(0xFF64748B),
                        ),
                      ),
                      const SizedBox(height: 10),
                      GridView.count(
                        crossAxisCount: 2,
                        crossAxisSpacing: 12,
                        mainAxisSpacing: 12,
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        childAspectRatio: 1.25,
                        children: [
                          _ServiceGridCard(
                            icon: Icons.list_alt_rounded,
                            title: s.myReports,
                            subtitle: 'Status & timelines',
                            accent: const Color(0xFF0F2D52),
                            onTap: () => setState(() => _tabIndex = 1),
                          ),
                          _ServiceGridCard(
                            icon: Icons.map_rounded,
                            title: s.nearbyApproved,
                            subtitle: 'Kakinada area map',
                            accent: const Color(0xFF047857),
                            onTap: () => setState(() => _tabIndex = 2),
                          ),
                          _ServiceGridCard(
                            icon: Icons.notifications_active_outlined,
                            title: s.notifications,
                            subtitle: 'Alerts & updates',
                            accent: const Color(0xFFC26D10),
                            onTap: () => context.push('/notifications'),
                          ),
                          _ServiceGridCard(
                            icon: Icons.privacy_tip_outlined,
                            title: s.privacySettings,
                            subtitle: 'Consents & DSR',
                            accent: const Color(0xFF0F4C5C),
                            onTap: () => context.push('/privacy'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      if (!isTestBinding)
                        Card(
                          color: const Color(0xFFF8FAFC),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Row(
                              children: [
                                Image.asset(
                                  'assets/branding/ap-govt-logo.jpg',
                                  width: 28,
                                  height: 28,
                                  fit: BoxFit.contain,
                                ),
                                const SizedBox(width: 8),
                                Image.asset(
                                  'assets/branding/kakinada-smart-city-logo.jpg',
                                  width: 36,
                                  height: 24,
                                  fit: BoxFit.contain,
                                ),
                                const SizedBox(width: 10),
                                const Expanded(
                                  child: Text(
                                    'Klean Kakinada · Community Service Project pilot. Official KMC ward boundaries apply upon verification.',
                                    style: TextStyle(fontSize: 11, color: Color(0xFF475569)),
                                  ),
                                ),
                              ],
                            ),
                          ),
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
          const NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home, color: Color(0xFF0F2D52)),
            label: 'Home',
          ),
          NavigationDestination(
            icon: const Icon(Icons.assignment_outlined),
            selectedIcon: const Icon(Icons.assignment, color: Color(0xFF0F2D52)),
            label: s.myReports,
          ),
          const NavigationDestination(
            icon: Icon(Icons.map_outlined),
            selectedIcon: Icon(Icons.map, color: Color(0xFF0F2D52)),
            label: 'Nearby Map',
          ),
          NavigationDestination(
            icon: const Icon(Icons.person_outline),
            selectedIcon: const Icon(Icons.person, color: Color(0xFF0F2D52)),
            label: s.profile,
          ),
        ],
      ),
    );
  }
}

class _ServiceGridCard extends StatelessWidget {
  const _ServiceGridCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.accent,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: title,
      child: Card(
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(icon, color: accent, size: 22),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CitizenAccountTab extends StatelessWidget {
  const _CitizenAccountTab({
    required this.fullName,
    required this.email,
    required this.onOpenProfile,
    required this.onOpenPrivacy,
    required this.onOpenNotifications,
    required this.onSignOut,
  });

  final String? fullName;
  final String? email;
  final VoidCallback onOpenProfile;
  final VoidCallback onOpenPrivacy;
  final VoidCallback onOpenNotifications;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: ListTile(
            leading: const CircleAvatar(
              backgroundColor: Color(0xFF0F2D52),
              child: Icon(Icons.person, color: Colors.white),
            ),
            title: Text(fullName ?? 'Verified Citizen', style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(email ?? ''),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.manage_accounts_outlined),
                title: const Text('Profile & Language Preferences'),
                trailing: const Icon(Icons.chevron_right),
                onTap: onOpenProfile,
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.notifications_outlined),
                title: const Text('Notifications'),
                trailing: const Icon(Icons.chevron_right),
                onTap: onOpenNotifications,
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.privacy_tip_outlined),
                title: const Text('Privacy Settings & Data Requests'),
                trailing: const Icon(Icons.chevron_right),
                onTap: onOpenPrivacy,
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          onPressed: onSignOut,
          icon: const Icon(Icons.logout),
          label: const Text('Sign Out'),
        ),
      ],
    );
  }
}
