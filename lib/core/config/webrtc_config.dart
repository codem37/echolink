/// Configurable STUN / TURN settings injected at build time via `--dart-define`.
///
/// Never hardcode private TURN keys or permanent API secrets in source control.
/// Recommended production setup: pass the Cloudflare Worker `/turn-credentials`
/// endpoint via `--dart-define=ECHOLINK_TURN_CREDENTIAL_URL=https://.../turn-credentials`.
class WebRtcConfig {
  WebRtcConfig._();

  static const String stunUrl = String.fromEnvironment(
    'ECHOLINK_STUN_URL',
    defaultValue: 'stun:stun.l.google.com:19302',
  );

  static const String fallbackStunUrl = String.fromEnvironment(
    'ECHOLINK_STUN_FALLBACK_URL',
    defaultValue: 'stun:stun1.l.google.com:19302',
  );

  /// Cloudflare Worker endpoint that verifies Firebase ID tokens and returns
  /// short-lived Cloudflare Realtime TURN ICE servers.
  static const String turnCredentialUrl = String.fromEnvironment(
    'ECHOLINK_TURN_CREDENTIAL_URL',
  );

  /// Optional diagnostic build flag to force `iceTransportPolicy: relay`.
  static const bool defaultForceRelay = bool.fromEnvironment(
    'ECHOLINK_FORCE_RELAY',
    defaultValue: false,
  );

  /// Optional static TURN overrides for local self-hosted coturn testing.
  static const String turnUrl = String.fromEnvironment('ECHOLINK_TURN_URL');
  static const String turnUsername =
      String.fromEnvironment('ECHOLINK_TURN_USER');
  static const String turnPassword =
      String.fromEnvironment('ECHOLINK_TURN_PASS');

  static bool get hasTurnEndpoint => turnCredentialUrl.trim().isNotEmpty;

  static bool get hasStaticTurn =>
      turnUrl.isNotEmpty && turnUsername.isNotEmpty && turnPassword.isNotEmpty;

  static Map<String, dynamic> buildIceConfiguration({
    List<Map<String, dynamic>> dynamicIceServers = const [],
    bool forceRelay = false,
  }) {
    final iceServers = <Map<String, dynamic>>[];

    if (!forceRelay) {
      iceServers.add({
        'urls': [stunUrl, fallbackStunUrl],
      });
    }

    if (dynamicIceServers.isNotEmpty) {
      iceServers.addAll(dynamicIceServers);
    } else if (hasStaticTurn) {
      iceServers.add({
        'urls': turnUrl,
        'username': turnUsername,
        'credential': turnPassword,
      });
    }

    return <String, dynamic>{
      'iceServers': iceServers,
      'iceTransportPolicy': forceRelay ? 'relay' : 'all',
      'sdpSemantics': 'unified-plan',
      'iceCandidatePoolSize': 4,
    };
  }
}
