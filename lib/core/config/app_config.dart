/// Application-level constants and pairing limits.
class AppConfig {
  AppConfig._();

  static const String appName = 'EchoLink';
  static const Duration inviteLifetime = Duration(minutes: 15);
  static const Duration sessionLifetime = Duration(hours: 4);
  static const int inviteCodeLength = 8;

  /// Explicit opt-in flag or automatic fallback when Firebase is not yet
  /// configured on the local machine.
  static const bool forceLocalPreview = bool.fromEnvironment(
    'ECHOLINK_LOCAL_PREVIEW',
    defaultValue: false,
  );
}
