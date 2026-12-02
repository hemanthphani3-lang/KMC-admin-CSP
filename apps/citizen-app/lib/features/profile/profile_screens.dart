import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/network/supabase_api_client.dart';
import '../../core/providers.dart';

class NotificationsScreen extends ConsumerWidget {
  const NotificationsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(appStringsProvider);
    return Scaffold(
      appBar: AppBar(title: Text(s.notifications)),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: ref.read(supabaseApiProvider).fetchNotifications(),
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(child: Text('${snap.error}'));
          }
          final rows = snap.data ?? [];
          if (rows.isEmpty) {
            return const Center(child: Text('No notifications yet.'));
          }
          return ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: rows.length,
            itemBuilder: (ctx, i) {
              final n = rows[i];
              final title = s.isTelugu ? (n['title_te'] ?? n['title_en']) : n['title_en'];
              final body = s.isTelugu ? (n['body_te'] ?? n['body_en']) : n['body_en'];
              return Card(
                child: ListTile(
                  title: Text('$title'),
                  subtitle: Text('$body\n${n['created_at']}'),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  final _newEmailCtrl = TextEditingController();
  String? _msg;

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(appStringsProvider);
    final auth = ref.watch(citizenAuthProvider);

    return Scaffold(
      appBar: AppBar(title: Text(s.profile)),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (_msg != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(_msg!, style: const TextStyle(color: Colors.teal)),
            ),
          ListTile(
            title: Text(auth.fullName ?? 'Verified Citizen'),
            subtitle: Text(auth.session?.email ?? ''),
          ),
          const Divider(),
          SwitchListTile(
            title: const Text('Telugu Language (తెలుగు)'),
            value: s.isTelugu,
            onChanged: (te) {
              ref.read(localeProvider.notifier).state =
                  te ? const Locale('te') : const Locale('en');
            },
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _newEmailCtrl,
            decoration: const InputDecoration(
              labelText: 'Request Verified Email Change',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          OutlinedButton(
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: () async {
              try {
                await ref.read(supabaseApiProvider).requestEmailChange(_newEmailCtrl.text);
                setState(() => _msg = 'Confirmation links dispatched to update your email.');
              } on ApiFailure catch (e) {
                setState(() => _msg = e.message);
              }
            },
            child: const Text('Update Email'),
          ),
          const SizedBox(height: 24),
          FilledButton.tonal(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: () => ref.read(citizenAuthProvider.notifier).signOut(),
            child: const Text('Sign Out'),
          ),
        ],
      ),
    );
  }
}

class PrivacySettingsScreen extends ConsumerStatefulWidget {
  const PrivacySettingsScreen({super.key});

  @override
  ConsumerState<PrivacySettingsScreen> createState() => _PrivacySettingsScreenState();
}

class _PrivacySettingsScreenState extends ConsumerState<PrivacySettingsScreen> {
  final _reasonCtrl = TextEditingController();
  String _reqType = 'data_export';
  String? _msg;

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(appStringsProvider);
    return Scaffold(
      appBar: AppBar(title: Text(s.privacySettings)),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text(
            'Your waste photos are stored in private access-controlled storage. Public maps never display your personal name, email, or phone.',
            style: TextStyle(fontSize: 13),
          ),
          const SizedBox(height: 16),
          if (_msg != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(_msg!, style: const TextStyle(color: Colors.teal)),
            ),
          DropdownButtonFormField<String>(
            initialValue: _reqType,
            decoration: const InputDecoration(
              labelText: 'Privacy / Data Subject Request Type',
              border: OutlineInputBorder(),
            ),
            items: const [
              DropdownMenuItem(value: 'data_export', child: Text('Export My Personal Data')),
              DropdownMenuItem(value: 'rectification', child: Text('Rectify Profile Record')),
              DropdownMenuItem(value: 'account_deletion', child: Text('Request Account Deletion')),
            ],
            onChanged: (v) => setState(() => _reqType = v ?? 'data_export'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _reasonCtrl,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Request Details (min 5 chars)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: () async {
              if (_reasonCtrl.text.trim().length < 5) {
                setState(() => _msg = 'Please enter at least 5 characters.');
                return;
              }
              try {
                await ref.read(supabaseApiProvider).callEdgeFunction(
                  'submit-data-subject-request',
                  {'requestType': _reqType, 'reason': _reasonCtrl.text.trim()},
                );
                setState(() {
                  _msg = 'Request submitted for municipal review.';
                  _reasonCtrl.clear();
                });
              } on ApiFailure catch (e) {
                setState(() => _msg = e.message);
              }
            },
            child: const Text('Submit Privacy Request'),
          ),
        ],
      ),
    );
  }
}
