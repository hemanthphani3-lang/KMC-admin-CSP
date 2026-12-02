import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/network/supabase_api_client.dart';
import '../../core/providers.dart';

class SplashOnboardingScreen extends ConsumerWidget {
  const SplashOnboardingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(appStringsProvider);
    final auth = ref.watch(citizenAuthProvider);

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                decoration: BoxDecoration(
                  color: const Color(0xFF0F2D52),
                  borderRadius: BorderRadius.circular(12),
                  border: const Border(
                    bottom: BorderSide(color: Color(0xFFC26D10), width: 3),
                  ),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
                child: Column(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(18),
                      child: Image.asset(
                        'assets/branding/citizen-app-logo.jpg',
                        width: 92,
                        height: 92,
                        fit: BoxFit.cover,
                        semanticLabel: 'Klean Kakinada public app logo',
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _CivicEmblem(
                          assetPath: 'assets/branding/ap-govt-logo.jpg',
                          label: 'Government of Andhra Pradesh emblem',
                          size: 38,
                        ),
                        const SizedBox(width: 10),
                        _CivicEmblem(
                          assetPath: 'assets/branding/kmc-logo.jpg',
                          label: 'Kakinada Municipal Corporation crest',
                          size: 40,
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
                            width: 48,
                            height: 32,
                            fit: BoxFit.contain,
                            semanticLabel: 'Kakinada Smart City logo',
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'KAKINADA MUNICIPAL CORPORATION DOMAIN',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Color(0xFFFCD34D),
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.1,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      s.appTitle,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      s.onboardingSubtitle,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Color(0xFFE2E8F0), fontSize: 13),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              Card(
                child: Container(
                  decoration: const BoxDecoration(
                    border: Border(
                      left: BorderSide(color: Color(0xFF0F2D52), width: 4),
                    ),
                  ),
                  padding: const EdgeInsets.all(14),
                  child: const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'PUBLIC SANITATION GRIEVANCE & SERVICE NOTICE',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.6,
                          color: Color(0xFF0F2D52),
                        ),
                      ),
                      SizedBox(height: 6),
                      Text(
                        'Citizen accounts require verified email authentication. Community Service Project pilot — geographic ward labels remain unconfirmed until official municipal GIS data is loaded.',
                        style: TextStyle(fontSize: 12, color: Color(0xFF334155), height: 1.4),
                      ),
                    ],
                  ),
                ),
              ),
              const Spacer(),
              if (auth.status == CitizenAuthStatus.unconfigured)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Text(
                    'Build configuration missing SUPABASE_URL / SUPABASE_PUBLISHABLE_KEY.',
                    style: TextStyle(color: Colors.red, fontSize: 12),
                    textAlign: TextAlign.center,
                  ),
                ),
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                onPressed: () => context.go('/login'),
                child: Text(s.getStarted),
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                onPressed: () {
                  final current = ref.read(localeProvider);
                  ref.read(localeProvider.notifier).state =
                      current.languageCode == 'en' ? const Locale('te') : const Locale('en');
                },
                child: Text(s.isTelugu ? 'Switch to English' : 'తెలుగులోకి మార్చండి (Telugu)'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CivicEmblem extends StatelessWidget {
  const _CivicEmblem({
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

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await ref.read(citizenAuthProvider.notifier).signIn(
            _emailCtrl.text.trim(),
            _passCtrl.text,
          );
    } on ApiFailure catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _forgotPassword() async {
    final email = _emailCtrl.text.trim();
    if (email.isEmpty) {
      setState(() => _error = 'Enter your email address first to reset password.');
      return;
    }
    try {
      await ref.read(supabaseApiProvider).resetPassword(email);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Password reset email sent if account exists.')),
        );
      }
    } on ApiFailure catch (e) {
      setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(appStringsProvider);
    final auth = ref.watch(citizenAuthProvider);

    return Scaffold(
      appBar: AppBar(title: Text('${s.appTitle} — ${s.login}')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFF0F2D52),
              borderRadius: BorderRadius.circular(10),
              border: const Border(bottom: BorderSide(color: Color(0xFFC26D10), width: 2.5)),
            ),
            child: Row(
              children: [
                const _CivicEmblem(
                  assetPath: 'assets/branding/kmc-logo.jpg',
                  label: 'KMC crest',
                  size: 48,
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'PUBLIC CITIZEN PORTAL',
                        style: TextStyle(
                          color: Color(0xFFFCD34D),
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.9,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Kakinada Sanitation Redressal',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                const _CivicEmblem(
                  assetPath: 'assets/branding/ap-govt-logo.jpg',
                  label: 'AP Govt emblem',
                  size: 40,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (auth.errorMessage != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: MaterialBanner(
                content: Text(auth.errorMessage!),
                actions: [
                  TextButton(
                    onPressed: () => ref.read(citizenAuthProvider.notifier).signOut(),
                    child: const Text('OK'),
                  )
                ],
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(_error!, style: const TextStyle(color: Colors.red)),
            ),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _emailCtrl,
                    keyboardType: TextInputType.emailAddress,
                    decoration: InputDecoration(labelText: s.email),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _passCtrl,
                    obscureText: true,
                    decoration: InputDecoration(labelText: s.password),
                  ),
                  const SizedBox(height: 18),
                  FilledButton(
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                    onPressed: _loading ? null : _submit,
                    child: _loading
                        ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                          )
                        : Text(s.login),
                  ),
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: _forgotPassword,
                      child: Text(s.forgotPassword),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          OutlinedButton(
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: () => context.go('/register'),
            child: Text(s.register),
          ),
        ],
      ),
    );
  }
}

class RegisterScreen extends ConsumerStatefulWidget {
  const RegisterScreen({super.key});

  @override
  ConsumerState<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends ConsumerState<RegisterScreen> {
  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  bool _acceptedTerms = false;
  bool _loading = false;
  String? _error;

  Future<void> _register() async {
    if (!_acceptedTerms) {
      setState(() => _error = 'Please accept the civic privacy notice and terms.');
      return;
    }
    if (_passCtrl.text.length < 8) {
      setState(() => _error = 'Password must be at least 8 characters.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await ref.read(citizenAuthProvider.notifier).signUp(
            fullName: _nameCtrl.text,
            email: _emailCtrl.text,
            password: _passCtrl.text,
          );
    } on ApiFailure catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(appStringsProvider);
    return Scaffold(
      appBar: AppBar(title: Text(s.register)),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(_error!, style: const TextStyle(color: Colors.red)),
            ),
          TextField(
            controller: _nameCtrl,
            decoration: InputDecoration(labelText: s.fullName, border: const OutlineInputBorder()),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _emailCtrl,
            keyboardType: TextInputType.emailAddress,
            decoration: InputDecoration(labelText: s.email, border: const OutlineInputBorder()),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _passCtrl,
            obscureText: true,
            decoration: InputDecoration(labelText: s.password, border: const OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          CheckboxListTile(
            value: _acceptedTerms,
            onChanged: (v) => setState(() => _acceptedTerms = v ?? false),
            title: const Text(
              'I accept the privacy notice and consent to complaint location collection.',
              style: TextStyle(fontSize: 13),
            ),
            controlAffinity: ListTileControlAffinity.leading,
          ),
          const SizedBox(height: 16),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
            onPressed: _loading ? null : _register,
            child: _loading ? const CircularProgressIndicator() : Text(s.register),
          ),
          TextButton(
            onPressed: () => context.go('/login'),
            child: Text(s.login),
          ),
        ],
      ),
    );
  }
}

class EmailVerificationScreen extends ConsumerStatefulWidget {
  const EmailVerificationScreen({super.key});

  @override
  ConsumerState<EmailVerificationScreen> createState() => _EmailVerificationScreenState();
}

class _EmailVerificationScreenState extends ConsumerState<EmailVerificationScreen> {
  String? _statusMsg;

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(appStringsProvider);
    final auth = ref.watch(citizenAuthProvider);

    return Scaffold(
      appBar: AppBar(title: Text(s.verifyEmailTitle)),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Icon(Icons.mark_email_unread_outlined, size: 56, color: Color(0xFF0F4C5C)),
            const SizedBox(height: 16),
            Text(s.verifyEmailBody, textAlign: TextAlign.center),
            if (auth.session?.email != null) ...[
              const SizedBox(height: 8),
              Text(
                auth.session!.email,
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ],
            if (_statusMsg != null) ...[
              const SizedBox(height: 12),
              Text(_statusMsg!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.teal)),
            ],
            const SizedBox(height: 24),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: () => ref.read(citizenAuthProvider.notifier).restore(),
              child: const Text('I Have Verified My Email'),
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: () async {
                final email = auth.session?.email;
                if (email == null) return;
                await ref.read(supabaseApiProvider).resendVerificationEmail(email);
                setState(() => _statusMsg = 'Verification email resent.');
              },
              child: Text(s.resendVerification),
            ),
            const Spacer(),
            TextButton(
              onPressed: () => ref.read(citizenAuthProvider.notifier).signOut(),
              child: const Text('Use Different Account'),
            ),
          ],
        ),
      ),
    );
  }
}
