import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/network/staff_api_client.dart';
import '../../core/providers.dart';

class StaffLoginScreen extends ConsumerStatefulWidget {
  const StaffLoginScreen({super.key});

  @override
  ConsumerState<StaffLoginScreen> createState() => _StaffLoginScreenState();
}

class _StaffLoginScreenState extends ConsumerState<StaffLoginScreen> {
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _tokenCtrl = TextEditingController();
  bool _inviteMode = false;
  bool _busy = false;
  String? _error;

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_inviteMode) {
        await ref.read(staffAuthProvider.notifier).acceptInvitation(
              email: _emailCtrl.text,
              password: _passCtrl.text,
              inviteToken: _tokenCtrl.text,
            );
      } else {
        await ref.read(staffAuthProvider.notifier).signIn(
              _emailCtrl.text,
              _passCtrl.text,
            );
      }
    } on StaffApiError catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(staffStringsProvider);
    final auth = ref.watch(staffAuthProvider);

    return Scaffold(
      appBar: AppBar(title: Text(s.appTitle)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFF0F2D52),
              borderRadius: BorderRadius.circular(12),
              border: const Border(
                bottom: BorderSide(color: Color(0xFFC26D10), width: 3),
              ),
            ),
            child: Column(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: Image.asset(
                    'assets/branding/staff-app-logo.jpg',
                    width: 88,
                    height: 88,
                    fit: BoxFit.cover,
                    semanticLabel: 'Klean Kakinada Staff app logo',
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _StaffEmblem(
                      assetPath: 'assets/branding/ap-govt-logo.jpg',
                      label: 'Government of Andhra Pradesh emblem',
                      size: 36,
                    ),
                    const SizedBox(width: 10),
                    _StaffEmblem(
                      assetPath: 'assets/branding/kmc-logo.jpg',
                      label: 'Kakinada Municipal Corporation crest',
                      size: 38,
                    ),
                    const SizedBox(width: 10),
                    Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Image.asset(
                        'assets/branding/kakinada-smart-city-logo.jpg',
                        width: 46,
                        height: 32,
                        fit: BoxFit.contain,
                        semanticLabel: 'Kakinada Smart City logo',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Text(
                  'SANITATION WORKFORCE & FIELD OPS',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Color(0xFFFCD34D),
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.0,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Sanitation Workers & Supervisors Only',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: Colors.white),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Provisioned municipal personnel portal. Public self-registration is disabled.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: Color(0xFFE2E8F0)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (auth.status == StaffAuthStatus.unconfigured)
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: Card(
                color: Colors.amber,
                child: Padding(
                  padding: EdgeInsets.all(12),
                  child: Text('Build missing SUPABASE_URL / SUPABASE_PUBLISHABLE_KEY.'),
                ),
              ),
            ),
          if (auth.errorMessage != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Card(
                color: Color(0xFFFEF2F2),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(auth.errorMessage!, style: const TextStyle(color: Color(0xFF991B1B))),
                ),
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Card(
                color: const Color(0xFFFEF2F2),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(_error!, style: const TextStyle(color: Color(0xFF991B1B))),
                ),
              ),
            ),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'First-time Staff Invitation Activation',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                    value: _inviteMode,
                    onChanged: (v) => setState(() => _inviteMode = v),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _emailCtrl,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'Invited Official Email',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _passCtrl,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Password',
                    ),
                  ),
                  if (_inviteMode) ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: _tokenCtrl,
                      decoration: const InputDecoration(
                        labelText: 'One-Time Invitation Token',
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  FilledButton(
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                    onPressed: _busy ? null : _submit,
                    child: _busy
                        ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                          )
                        : Text(_inviteMode ? 'Activate Staff Account' : 'Sign In'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StaffEmblem extends StatelessWidget {
  const _StaffEmblem({
    required this.assetPath,
    required this.label,
    required this.size,
  });

  final String assetPath;
  final String label;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(3),
      decoration: const BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
      ),
      child: ClipOval(
        child: Image.asset(
          assetPath,
          fit: BoxFit.contain,
          semanticLabel: label,
        ),
      ),
    );
  }
}
