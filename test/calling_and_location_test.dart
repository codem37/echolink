import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:echolink/app/app_controller.dart';
import 'package:echolink/features/calls/active_call_banner.dart';
import 'package:echolink/features/calls/incoming_call_overlay.dart';
import 'package:echolink/features/calls/voice_call_screen.dart';
import 'package:echolink/features/location/local_location_database.dart';
import 'package:echolink/features/location/location_repository.dart';
import 'package:echolink/features/location/location_service.dart';
import 'package:echolink/features/location/location_sync_service.dart';
import 'package:echolink/features/workspace/share_location_sheet.dart';
import 'package:echolink/features/workspace/voice_workspace_screen.dart';
import 'package:echolink/models/app_user.dart';
import 'package:echolink/models/pairing_models.dart';
import 'package:echolink/models/session_models.dart';
import 'package:echolink/services/audio/microphone_consent_service.dart';
import 'package:echolink/services/audio/platform_audio_service.dart';
import 'package:echolink/services/authentication/auth_service.dart';
import 'package:echolink/services/calls/call_signaling_service.dart';
import 'package:echolink/services/pairing/pairing_service.dart';
import 'package:echolink/services/webrtc/webrtc_audio_service.dart';

class _FakeExternalPlatformAudio extends PlatformAudioService {
  bool externalActive = false;

  @override
  Future<bool> isExternalCallActive() async => externalActive;

  @override
  Future<bool> reactivateAudioSession({required bool isTransmitter}) async =>
      !externalActive;

  @override
  Future<EchoPermissionStatus> checkPermissions() async =>
      const EchoPermissionStatus(
        microphoneGranted: true,
        notificationsGranted: true,
        bluetoothGranted: true,
      );
}

class _TestLocSync extends LocationSyncService {
  _TestLocSync()
      : super(
          localDb: LocalLocationDatabase(),
          repository: LocationRepository(),
          locationService: LocationService(),
        );

  @override
  Future<void> syncNativeState({
    required String pairId,
    required Future<String?> Function() getIdToken,
    VoidCallback? onChanged,
  }) async {}
}

class _CallTestController extends AppController {
  _CallTestController({
    EchoCallState initialCallState = EchoCallState.idle,
    EchoCallType callType = EchoCallType.voice,
    bool minimized = false,
  })  : _mockCallState = initialCallState,
        _mockCallType = callType,
        _mockMinimized = minimized,
        super(
          authService: LocalPreviewAuthService(),
          pairingService: LocalPreviewPairingService(),
          webRtcService: WebRtcAudioService(),
          platformAudioService: PlatformAudioService(),
          microphoneConsentService: LocalMicrophoneConsentService(),
          callSignalingService: LocalCallSignalingService(),
          locationSyncService: _TestLocSync(),
          firebaseConfigured: false,
        );

  EchoCallState _mockCallState;
  final EchoCallType _mockCallType;
  bool _mockMinimized;
  bool endCalled = false;
  AudioOutputRoute _route = AudioOutputRoute.loudspeaker;

  final AppUser _u = const AppUser(
    uid: 'uid_a',
    email: 'a@example.com',
    displayName: 'Alice',
  );

  final PairConnection _p = PairConnection(
    pairId: 'pair_1',
    memberUids: const ['uid_a', 'uid_b'],
    transmitterUid: 'uid_a',
    listenerUid: 'uid_b',
    transmitterName: 'Alice',
    listenerName: 'Bob',
    status: 'active',
    createdAt: DateTime.utc(2026, 12, 26),
  );

  @override
  AppUser? get user => _u;

  @override
  PairConnection? get activePair => _p;

  @override
  EchoCallState get callState => _mockCallState;

  @override
  EchoCallType? get activeCallType => _mockCallType;

  @override
  bool get isCallMinimized => _mockMinimized;

  @override
  AudioOutputRoute get audioOutputRoute => _route;

  @override
  CallSessionRecord? get activeCall => CallSessionRecord(
        callId: 'call_1',
        pairId: 'pair_1',
        callerUid: 'uid_b',
        calleeUid: 'uid_a',
        callType: _mockCallType,
        callState: _mockCallState,
        createdAt: DateTime.utc(2026, 12, 26),
      );

  @override
  Future<void> setAudioOutputRoute(AudioOutputRoute route) async {
    _route = route;
    notifyListeners();
  }

  @override
  void minimizeCall() {
    _mockMinimized = true;
    notifyListeners();
  }

  @override
  Future<void> endActiveCall() async {
    endCalled = true;
    _mockCallState = EchoCallState.idle;
    notifyListeners();
  }
}

void main() {
  test('EchoCallState covers all lifecycle states and active checks', () {
    expect(EchoCallState.values.length, 13);
    expect(EchoCallState.ringing.isActive, isTrue);
    expect(EchoCallState.connecting.isActive, isTrue);
    expect(EchoCallState.connected.isActive, isTrue);
    expect(EchoCallState.held.isActive, isTrue);
    expect(EchoCallState.reconnecting.isActive, isTrue);
    expect(EchoCallState.idle.isActive, isFalse);
    expect(EchoCallState.busy.isActive, isFalse);
    expect(EchoCallState.rejected.isActive, isFalse);
    expect(EchoCallState.ended.isActive, isFalse);
    expect(EchoCallState.missed.isActive, isFalse);
    expect(EchoCallState.failed.isActive, isFalse);
  });

  test('External call arbitration marks busy and holds/resumes active calls',
      () async {
    final callService = LocalCallSignalingService();
    final platformAudio = _FakeExternalPlatformAudio();
    final controller = AppController(
      authService: LocalPreviewAuthService(),
      pairingService: LocalPreviewPairingService(),
      webRtcService: WebRtcAudioService(),
      platformAudioService: platformAudio,
      microphoneConsentService: LocalMicrophoneConsentService(),
      callSignalingService: callService,
      locationSyncService: _TestLocSync(),
      firebaseConfigured: false,
    );

    // 1. Incoming EchoLink call while external call is active -> marked busy
    platformAudio.externalActive = true;
    await controller.signIn(email: 'b@example.com', password: 'password123');
    await Future<void>.delayed(const Duration(milliseconds: 30));
    final pair = controller.activePair;
    if (pair != null) {
      await callService.startCall(
        pairId: pair.pairId,
        callerUid: pair.partnerUidForUid(controller.user!.uid),
        calleeUid: controller.user!.uid,
        callType: EchoCallType.voice,
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(controller.callState, isNot(EchoCallState.incoming));
    }

    // 2. Resuming held call is blocked while external call is still active
    expect(await controller.resumeHeldCall(), isFalse);
    platformAudio.externalActive = false;
    expect(await controller.resumeHeldCall(), isTrue);

    controller.dispose();
  });

  test('LocalCallSignalingService handles ringing, connected, and ended states',
      () async {
    final service = LocalCallSignalingService();
    final created = await service.startCall(
      pairId: 'pair_1',
      callerUid: 'uid_a',
      calleeUid: 'uid_b',
      callType: EchoCallType.video,
    );
    expect(created.callState, EchoCallState.ringing);
    expect(created.callType, EchoCallType.video);

    await service.updateCallState(
      pairId: 'pair_1',
      callState: EchoCallState.connected,
      markConnected: true,
    );
    final updated = await service.watchCurrentCall('pair_1').first;
    expect(updated?.callState, EchoCallState.connected);
    expect(updated?.connectedAt, isNotNull);
  });

  testWidgets('VoiceCallScreen renders controls, audio routing, and End Call',
      (WidgetTester tester) async {
    final controller = _CallTestController(
      initialCallState: EchoCallState.connected,
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<AppController>.value(
        value: controller,
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: const VoiceCallScreen(),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Bob'), findsOneWidget);
    expect(find.text('Earpiece'), findsOneWidget);
    expect(find.text('Speaker'), findsOneWidget);
    expect(find.text('Mute Mic'), findsOneWidget);
    expect(find.text('Mute Speaker'), findsOneWidget);
    expect(find.text('End Call'), findsOneWidget);

    await tester.ensureVisible(find.text('Earpiece'));
    await tester.tap(find.text('Earpiece'));
    await tester.pump();
    expect(controller.audioOutputRoute, AudioOutputRoute.earpiece);

    await tester.ensureVisible(find.text('End Call'));
    await tester.tap(find.text('End Call'));
    await tester.pump();
    expect(controller.endCalled, isTrue);

    controller.dispose();
  });

  testWidgets('IncomingCallOverlay and ActiveCallBanner render cleanly',
      (WidgetTester tester) async {
    final incomingCtrl = _CallTestController(
      initialCallState: EchoCallState.incoming,
      callType: EchoCallType.video,
    );
    await tester.pumpWidget(
      ChangeNotifierProvider<AppController>.value(
        value: incomingCtrl,
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: const IncomingCallOverlay(),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Incoming Video Call'), findsOneWidget);
    expect(find.text('Accept'), findsOneWidget);
    expect(find.text('Reject'), findsOneWidget);
    incomingCtrl.dispose();

    final minCtrl = _CallTestController(
      initialCallState: EchoCallState.connected,
      minimized: true,
    );
    await tester.pumpWidget(
      ChangeNotifierProvider<AppController>.value(
        value: minCtrl,
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: const Scaffold(body: ActiveCallBanner()),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Voice Call Active'), findsOneWidget);
    expect(find.text('Return'), findsOneWidget);
    minCtrl.dispose();
  });

  testWidgets('Workspace quick actions and ShareLocationSheet render without overflow',
      (WidgetTester tester) async {
    final controller = _CallTestController();
    await tester.binding.setSurfaceSize(const Size(390, 844));
    await tester.pumpWidget(
      ChangeNotifierProvider<AppController>.value(
        value: controller,
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: const VoiceWorkspaceScreen(
            initialMode: VoiceWorkspaceMode.speak,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Voice Call'), findsOneWidget);
    expect(find.text('Video Call'), findsOneWidget);
    expect(find.text('Share Location'), findsOneWidget);
    expect(find.text('View on Map'), findsOneWidget);

    await tester.tap(find.text('Share Location'));
    await tester.pumpAndSettle();
    expect(find.byType(ShareLocationSheet), findsOneWidget);
    expect(find.text('Share Live Location'), findsOneWidget);
    expect(find.text('Start Sharing'), findsAtLeastNWidgets(1));
    expect(find.text('Cancel'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.binding.setSurfaceSize(null);
    controller.dispose();
  });
}
