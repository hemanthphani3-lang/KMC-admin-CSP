class StaffAppConfig {
  const StaffAppConfig({
    required this.supabaseUrl,
    required this.supabasePublishableKey,
    required this.environment,
  });

  final String supabaseUrl;
  final String supabasePublishableKey;
  final String environment;

  bool get isConfigured =>
      (supabaseUrl.startsWith('https://') ||
          supabaseUrl.startsWith('http://10.0.2.2') ||
          supabaseUrl.startsWith('http://127.0.0.1') ||
          supabaseUrl.startsWith('http://localhost')) &&
      supabasePublishableKey.length > 10 &&
      !supabasePublishableKey.contains('replace_me');

  factory StaffAppConfig.fromEnvironment() {
    return const StaffAppConfig(
      supabaseUrl: String.fromEnvironment('SUPABASE_URL'),
      supabasePublishableKey: String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY'),
      environment: String.fromEnvironment('APP_ENV', defaultValue: 'development'),
    );
  }
}
