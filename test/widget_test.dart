import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:echolink/app/app_controller.dart';
import 'package:echolink/app/echolink_app.dart';
import 'package:echolink/core/config/webrtc_config.dart';
import 'package:echolink/core/theme/app_theme.dart';
import 'package:echolink/features/workspace/voice_workspace_screen.dart';
import 'package:echolink/models/app_user.dart';
import 'package:echolink/models/pairing_models.dart';
import 'package:echolink/models/session_models.dart';
import 'package:echolink/models/turn_quota_status.dart';
import 'package:echolink/widgets/turn_usage_card.dart';
import 'package:echolink/services/audio/platform_audio_service.dart';
import 'package:echolink/services/authentication/auth_service.dart';
import 'package:echolink/services/pairing/pairing_service.dart';
import 'package:echolink/services/webrtc/turn_credential_service.dart';
import 'package:echolink/services/webrtc/webrtc_audio_service.dart';

void main() {
  testWidgets('Welcome screen renders and shows Local Preview banner',
      (WidgetTester tester) async {
    final controller = AppController(
      authService: LocalPreviewAuthService(),
      pairingService: LocalPreviewPairingService(),
      webRtcService: WebRtcAudioService(),
      platformAudioService: PlatformAudioService(),
      firebaseConfigured: false,
    );

    await tester.pumpWidget(EchoLinkApp(controller: controller));
    await tester.pump();

    expect(find.text('EchoLink'), findsOneWidget);
    expect(find.text('Create Account'), findsOneWidget);
    expect(find.text('Sign In'), findsOneWidget);
    expect(find.textContaining('Local Preview Mode'), findsOneWidget);
  });

  testWidgets('Welcome screen handles short and zero-height viewports safely',
      (WidgetTester tester) async {
    final controller = AppController(
      authService: LocalPreviewAuthService(),
      pairingService: LocalPreviewPairingService(),
      webRtcService: WebRtcAudioService(),
      platformAudioService: PlatformAudioService(),
      firebaseConfigured: true,
    );

    // Extremely short viewport (height < 40px) must not throw negative BoxConstraints.
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: Size(360, 20)),
        child: SizedBox(
          width: 360,
          height: 20,
          child: EchoLinkApp(controller: controller),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);

    // Short phone viewport (320x420) renders and scrolls without overflow.
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: Size(320, 420)),
        child: SizedBox(
          width: 320,
          height: 420,
          child: EchoLinkApp(controller: controller),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('EchoLink'), findsOneWidget);
  });

  test('PairConnection enforces two-member role lookup', () {
    final pair = PairConnection(
      pairId: 'pair-1',
      memberUids: const ['uid-a', 'uid-b'],
      transmitterUid: 'uid-a',
      listenerUid: 'uid-b',
      transmitterName: 'Alice',
      listenerName: 'Bob',
      status: 'active',
      createdAt: DateTime(2026, 1, 1),
    );

    expect(pair.isActive, isTrue);
    expect(pair.roleForUid('uid-a'), PairRole.transmitter);
    expect(pair.roleForUid('uid-b'), PairRole.listener);
    expect(pair.partnerNameForUid('uid-a'), 'Bob');
    expect(pair.partnerNameForUid('uid-b'), 'Alice');
  });

  test('WebRtcConfig builds all and relay-only ICE configurations', () {
    final normal = WebRtcConfig.buildIceConfiguration(
      dynamicIceServers: const [
        {
          'urls': ['turn:turn.cloudflare.com:3478?transport=udp'],
          'username': 'u',
          'credential': 'p',
        }
      ],
      forceRelay: false,
    );
    expect(normal['iceTransportPolicy'], 'all');
    expect((normal['iceServers'] as List).length, 2);

    final relayOnly = WebRtcConfig.buildIceConfiguration(
      dynamicIceServers: const [
        {
          'urls': ['turns:turn.cloudflare.com:443?transport=tcp'],
          'username': 'u',
          'credential': 'p',
        }
      ],
      forceRelay: true,
    );
    expect(relayOnly['iceTransportPolicy'], 'relay');
    expect((relayOnly['iceServers'] as List).length, 1);
    expect(WebRtcConnectionPhase.connected.label, 'Connected');
  });

  test('TurnQuotaStatus parses GREEN, ORANGE, RED, and STOPPED states', () {
    final green = TurnQuotaStatus.fromJson({
      'monthlyLimitGB': 800,
      'usedGB': 120.5,
      'remainingGB': 679.5,
      'warningLevel': 'GREEN',
      'turnAvailable': true,
      'relayEnabled': true,
      'resetAt': '2027-01-01T00:00:00.000Z',
      'lastUpdatedAt': '2026-12-23T11:00:00.000Z',
    });
    expect(green.warningLevel, TurnWarningLevel.green);
    expect(green.turnAvailable, isTrue);

    final orange = TurnQuotaStatus.fromJson({
      'monthlyLimitGB': 800,
      'usedGB': 700,
      'remainingGB': 100,
      'warningLevel': 'ORANGE',
      'turnAvailable': true,
      'relayEnabled': true,
      'resetAt': '2027-01-01T00:00:00.000Z',
    });
    expect(orange.warningLevel, TurnWarningLevel.orange);

    final red = TurnQuotaStatus.fromJson({
      'monthlyLimitGB': 800,
      'usedGB': 760,
      'remainingGB': 40,
      'warningLevel': 'RED',
      'turnAvailable': true,
      'relayEnabled': true,
      'resetAt': '2027-01-01T00:00:00.000Z',
    });
    expect(red.warningLevel, TurnWarningLevel.red);

    final stopped = TurnQuotaStatus.fromJson({
      'monthlyLimitGB': 800,
      'usedGB': 800,
      'remainingGB': 0,
      'warningLevel': 'STOPPED',
      'turnAvailable': false,
      'relayEnabled': false,
      'reason':
          'Monthly relay allowance reached. EchoLink has automatically stopped TURN usage to protect your free allowance.',
      'resetAt': '2027-01-01T00:00:00.000Z',
    });
    expect(stopped.warningLevel, TurnWarningLevel.stopped);
    expect(stopped.turnAvailable, isFalse);
    expect(stopped.progressFraction, 1.0);
  });

  testWidgets('TurnUsageCard displays usage meter and hard-stop notice',
      (WidgetTester tester) async {
    final stopped = TurnQuotaStatus(
      monthlyLimitGB: 800,
      usedGB: 800,
      remainingGB: 0,
      warningLevel: TurnWarningLevel.stopped,
      turnAvailable: false,
      relayEnabled: false,
      resetAt: DateTime.utc(2027, 1, 1),
      lastUpdatedAt: DateTime.utc(2026, 12, 23, 11, 0),
      reason:
          'Monthly relay allowance reached. EchoLink has automatically stopped TURN usage to protect your free allowance. Direct connections may still work. Relay service will reset next month.',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TurnUsageCard(
            status: stopped,
            endpointConfigured: true,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.textContaining('TURN RELAY UNAVAILABLE'), findsOneWidget);
    expect(find.textContaining('800.00 GB used'), findsOneWidget);
    expect(find.textContaining('0.00 GB left of 800 GB'), findsOneWidget);
    expect(
      find.textContaining('Monthly relay allowance reached'),
      findsOneWidget,
    );
  });

  test('TurnCredentialService parses real Cloudflare iceServers, single-object, empty, and malformed responses', () {
    final service = TurnCredentialService(
      endpointOverride: 'https://example.workers.dev/turn-credentials',
    );

    const realCloudflareBody = '''
    {
      "iceServers": [
        {
          "urls": [
            "stun:stun.cloudflare.com:3478",
            "stun:stun.cloudflare.com:53"
          ]
        },
        {
          "urls": [
            "turn:turn.cloudflare.com:3478?transport=udp",
            "turn:turn.cloudflare.com:53?transport=udp",
            "turn:turn.cloudflare.com:3478?transport=tcp",
            "turn:turn.cloudflare.com:80?transport=tcp",
            "turns:turn.cloudflare.com:5349?transport=tcp",
            "turns:turn.cloudflare.com:443?transport=tcp"
          ],
          "username": "u_test",
          "credential": "c_test"
        }
      ],
      "ttl": 3600
    }
    ''';

    final parsed = service.parseCredentialsResponse(
      realCloudflareBody,
      httpStatus: 200,
    );
    expect(parsed.iceServers.length, 2);
    expect(parsed.diagnostics.workerServersCount, 2);
    expect(parsed.diagnostics.parsedTurnServersCount, 1);
    expect(parsed.diagnostics.hasUdp, isTrue);
    expect(parsed.diagnostics.hasTcp, isTrue);
    expect(parsed.diagnostics.hasTls, isTrue);
    expect(parsed.diagnostics.hasCredentials, isTrue);

    final rtcConfig = WebRtcConfig.buildIceConfiguration(
      dynamicIceServers: parsed.iceServers,
      forceRelay: false,
    );
    expect((rtcConfig['iceServers'] as List).length, 3);

    // Single-object iceServers shape
    const singleObjBody = '''
    {
      "iceServers": {
        "urls": "turn:turn.cloudflare.com:3478?transport=udp",
        "username": "u_single",
        "credential": "c_single"
      },
      "ttl": 3600
    }
    ''';
    final parsedSingle = service.parseCredentialsResponse(
      singleObjBody,
      httpStatus: 200,
    );
    expect(parsedSingle.diagnostics.parsedTurnServersCount, 1);
    expect(parsedSingle.diagnostics.hasUdp, isTrue);
    expect(parsedSingle.diagnostics.hasCredentials, isTrue);

    // Empty iceServers array sets errorSummary
    final parsedEmpty = service.parseCredentialsResponse(
      '{"iceServers": [], "ttl": 3600}',
      httpStatus: 200,
    );
    expect(parsedEmpty.iceServers, isEmpty);
    expect(parsedEmpty.diagnostics.parsedTurnServersCount, 0);
    expect(
      parsedEmpty.diagnostics.errorSummary,
      contains('0 TURN servers'),
    );

    // Malformed JSON throws FormatException
    expect(
      () => service.parseCredentialsResponse('not-json', httpStatus: 200),
      throwsFormatException,
    );
  });

  test('TurnCredentialService surfaces HTTP failures, does not cache 0 TURN servers, and preserves STUN fallback', () async {
    var responseCode = 200;
    var responseBody = '{"iceServers": [], "ttl": 3600}';
    var requestCount = 0;

    final service = TurnCredentialService(
      endpointOverride: 'https://example.workers.dev/turn-credentials',
      httpClientFactory: () => _FakeHttpClient(
        onPost: () {
          requestCount++;
          return (statusCode: responseCode, body: responseBody);
        },
      ),
    );

    // Case 1: 200 OK with 0 TURN servers -> sets errorSummary, does NOT cache, keeps STUN fallback
    final first = await service.getIceServers(
      getFirebaseIdToken: () async => 'fake-id-token',
      requireTurn: false,
    );
    expect(first, isEmpty);
    expect(service.lastDiagnostics.httpStatus, 200);
    expect(service.lastDiagnostics.parsedTurnServersCount, 0);
    expect(service.lastDiagnostics.errorSummary, contains('0 TURN servers'));

    // Second call must hit the server again (not cached)
    responseCode = 502;
    responseBody = jsonEncode({'error': 'Upstream Cloudflare TURN error'});
    final second = await service.getIceServers(
      getFirebaseIdToken: () async => 'fake-id-token',
      requireTurn: false,
    );
    expect(requestCount, 2);
    expect(second, isEmpty);
    expect(service.lastDiagnostics.httpStatus, 502);
    expect(
      service.lastDiagnostics.errorSummary,
      'HTTP 502: Upstream Cloudflare TURN error',
    );

    // Direct STUN config still works in normal mode despite 0 TURN servers
    final stunOnly = WebRtcConfig.buildIceConfiguration(
      dynamicIceServers: second,
      forceRelay: false,
    );
    expect(stunOnly['iceTransportPolicy'], 'all');
    expect((stunOnly['iceServers'] as List).length, 1);
  });

  test('WebRtcAudioService handles audio interruption transitions, manual mute preservation, and recovery failures', () async {
    final service = WebRtcAudioService();

    // 1. Interruption began sets Audio Interrupted diagnostics and pauses mic
    service.setManualMicMuted(true);
    service.handleInterruptionBegan(isTransmitter: true);
    expect(service.currentDiagnostics.phase, WebRtcConnectionPhase.interrupted);
    expect(service.currentDiagnostics.phase.label, 'Audio Interrupted');
    expect(service.currentDiagnostics.audioInterrupted, isTrue);
    expect(service.isInterruptionPausedMic, isTrue);
    expect(service.isManualMicMuted, isTrue);

    // 2. Interruption ended with shouldResume=false keeps mic paused & interrupted
    final denied = await service.handleInterruptionEnded(
      shouldResume: false,
      sessionReactivated: false,
      isTransmitter: true,
    );
    expect(denied, isFalse);
    expect(service.currentDiagnostics.phase, WebRtcConnectionPhase.interrupted);
    expect(service.isInterruptionPausedMic, isTrue);

    // 3. Interruption ended with sessionReactivated=false transitions to failed
    final failedReactivate = await service.handleInterruptionEnded(
      shouldResume: true,
      sessionReactivated: false,
      isTransmitter: true,
    );
    expect(failedReactivate, isFalse);
    expect(service.currentDiagnostics.phase, WebRtcConnectionPhase.failed);
    expect(service.isInterruptionPausedMic, isTrue);

    // 4. Interruption ended with shouldResume=true & sessionReactivated=true clears
    // interruption pause while preserving manual mute state
    final resumed = await service.handleInterruptionEnded(
      shouldResume: true,
      sessionReactivated: true,
      isTransmitter: true,
    );
    expect(resumed, isTrue);
    expect(service.currentDiagnostics.audioInterrupted, isFalse);
    expect(service.isInterruptionPausedMic, isFalse);
    expect(service.isManualMicMuted, isTrue);

    // 5. Listener interruption & recovery
    service.setLocalPlaybackMuted(true);
    service.handleInterruptionBegan(isTransmitter: false);
    expect(service.currentDiagnostics.phase, WebRtcConnectionPhase.interrupted);
    final listenerResumed = await service.handleInterruptionEnded(
      shouldResume: true,
      sessionReactivated: true,
      isTransmitter: false,
    );
    expect(listenerResumed, isTrue);
    expect(service.isLocalMuted, isTrue);
    expect(service.currentDiagnostics.audioInterrupted, isFalse);
  });

  testWidgets(
      'VoiceWorkspaceScreen speak mode renders Android GPS controls without infinite width or overflow',
      (WidgetTester tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
    });

    final controller = _TestTransmitterController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: Size(360, 780)),
        child: SizedBox(
          width: 360,
          height: 780,
          child: ChangeNotifierProvider<AppController>.value(
            value: controller,
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              home: const VoiceWorkspaceScreen(
                initialMode: VoiceWorkspaceMode.speak,
                initialTabIndex: 1,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);

    final shareLocationFinder = find.text('Share Location');
    expect(shareLocationFinder, findsOneWidget);

    await tester.ensureVisible(shareLocationFinder);
    await tester.tap(shareLocationFinder);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(controller.startGpsCalls, 1);
    expect(find.text('Stop Sharing'), findsOneWidget);

    await tester.ensureVisible(find.text('Stop Sharing'));
    await tester.tap(find.text('Stop Sharing'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(controller.stopGpsCalls, 1);
    expect(find.text('Share Location'), findsOneWidget);
    expect(find.textContaining('Last upload:'), findsOneWidget);
    expect(find.textContaining('Pending:'), findsOneWidget);

    // Switch to Settings tab and verify Delete confirmation dialog
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    final deleteFinder = find.text('Delete Location History');
    expect(deleteFinder, findsOneWidget);
    await tester.ensureVisible(deleteFinder);
    await tester.tap(deleteFinder);
    await tester.pumpAndSettle();
    expect(find.text('Delete location history?'), findsOneWidget);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(controller.deleteGpsCalls, 1);
  });

  testWidgets(
      'VoiceWorkspaceScreen renders without overflow on small phone (320x568) and large text (1.6x)',
      (WidgetTester tester) async {
    final controller = _TestTransmitterController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(320, 568),
          textScaler: TextScaler.linear(1.6),
        ),
        child: SizedBox(
          width: 320,
          height: 568,
          child: ChangeNotifierProvider<AppController>.value(
            value: controller,
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              home: const VoiceWorkspaceScreen(
                initialMode: VoiceWorkspaceMode.speak,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Map'));
    await tester.pump();
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Settings'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}

class _TestTransmitterController extends AppController {
  _TestTransmitterController()
      : super(
          authService: LocalPreviewAuthService(),
          pairingService: LocalPreviewPairingService(),
          webRtcService: WebRtcAudioService(),
          platformAudioService: PlatformAudioService(),
          firebaseConfigured: true,
        );

  bool _tracking = false;
  int startGpsCalls = 0;
  int stopGpsCalls = 0;
  int deleteGpsCalls = 0;

  @override
  AppUser? get user => const AppUser(
        uid: 'uid-a',
        email: 'alice@example.com',
        displayName: 'Alice',
        emailVerified: true,
      );

  @override
  PairConnection? get activePair => PairConnection(
        pairId: 'pair-1',
        memberUids: const ['uid-a', 'uid-b'],
        transmitterUid: 'uid-a',
        listenerUid: 'uid-b',
        transmitterName: 'Alice',
        listenerName: 'Bob',
        status: 'active',
        createdAt: DateTime(2026, 1, 1),
      );

  @override
  bool get isLocationSharing => _tracking;

  @override
  Future<bool> startLocationSharing() async {
    startGpsCalls++;
    _tracking = true;
    notifyListeners();
    return true;
  }

  @override
  Future<void> stopLocationSharing() async {
    stopGpsCalls++;
    _tracking = false;
    notifyListeners();
  }

  @override
  Future<bool> deleteLocationHistory() async {
    deleteGpsCalls++;
    _tracking = false;
    notifyListeners();
    return true;
  }
}

class _FakeHttpClient implements HttpClient {
  _FakeHttpClient({required this.onPost});

  final ({int statusCode, String body}) Function() onPost;

  @override
  Duration? connectionTimeout;

  @override
  Future<HttpClientRequest> postUrl(Uri url) async {
    final res = onPost();
    return _FakeHttpClientRequest(res.statusCode, res.body);
  }

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpClientRequest implements HttpClientRequest {
  _FakeHttpClientRequest(this._statusCode, this._body);

  final int _statusCode;
  final String _body;

  @override
  final HttpHeaders headers = _FakeHttpHeaders();

  @override
  void write(Object? object) {}

  @override
  Future<HttpClientResponse> close() async =>
      _FakeHttpClientResponse(_statusCode, _body);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpHeaders implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpClientResponse extends Stream<List<int>>
    implements HttpClientResponse {
  _FakeHttpClientResponse(this._statusCode, this._body);

  final int _statusCode;
  final String _body;

  @override
  int get statusCode => _statusCode;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.fromIterable([utf8.encode(_body)]).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
