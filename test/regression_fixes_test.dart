import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'package:echolink/app/app_controller.dart';
import 'package:echolink/features/location/local_location_database.dart';
import 'package:echolink/features/location/location_repository.dart';
import 'package:echolink/features/location/location_service.dart';
import 'package:echolink/features/location/location_sync_service.dart';
import 'package:echolink/models/pairing_models.dart';
import 'package:echolink/models/session_models.dart';
import 'package:echolink/services/audio/partner_ping_service.dart';
import 'package:echolink/services/audio/platform_audio_service.dart';
import 'package:echolink/services/authentication/auth_service.dart';
import 'package:echolink/services/calls/call_signaling_service.dart';
import 'package:echolink/services/pairing/pairing_service.dart';
import 'package:echolink/services/webrtc/turn_credential_service.dart';
import 'package:echolink/services/webrtc/webrtc_audio_service.dart';

class _FakePlatformAudio extends PlatformAudioService {
  int stopAudioSessionCalls = 0;
  int playBundledToneCalls = 0;

  @override
  Future<EchoPermissionStatus> checkPermissions() async =>
      const EchoPermissionStatus(
        microphoneGranted: true,
        notificationsGranted: true,
        bluetoothGranted: true,
        cameraGranted: true,
      );

  @override
  Future<bool> requestMicrophonePermission() async => true;

  @override
  Future<bool> requestCameraPermission() async => true;

  @override
  Future<bool> requestNotificationPermission() async => true;

  @override
  Future<bool> isExternalCallActive() async => false;

  @override
  Future<bool> startVoiceForegroundSession({
    required String partnerName,
    required bool includeMicrophone,
    required bool includeMediaPlayback,
    String callType = 'voice',
    bool isMuted = false,
  }) async =>
      true;

  @override
  Future<void> stopAudioSession() async {
    stopAudioSessionCalls++;
  }

  @override
  Future<void> playBundledTone() async {
    playBundledToneCalls++;
  }
}

class _FailingWebRtcService extends WebRtcAudioService {
  _FailingWebRtcService()
      : super(turnCredentialService: TurnCredentialService());

  int disposeSessionCalls = 0;

  @override
  Future<String> startTransmitterSession({
    required PairConnection pair,
    required String transmitterUid,
    bool forceRelay = false,
    bool includeVideo = false,
    String? callId,
  }) async {
    throw StateError('Simulated WebRTC start failure');
  }

  @override
  Future<void> disposeSession() async {
    disposeSessionCalls++;
  }
}

class _FakeCallController extends AppController {
  _FakeCallController({
    required CallSignalingService callSignalingService,
    required WebRtcAudioService webRtcService,
    required PlatformAudioService platformAudioService,
    LocationSyncService? locationSyncService,
  }) : super(
          authService: LocalPreviewAuthService(),
          pairingService: LocalPreviewPairingService(),
          webRtcService: webRtcService,
          platformAudioService: platformAudioService,
          callSignalingService: callSignalingService,
          locationSyncService: locationSyncService,
          firebaseConfigured: false,
        );
}

class _FakeTrack implements MediaStreamTrack {
  _FakeTrack({this.enabled = true});

  @override
  bool enabled;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeStream implements MediaStream {
  _FakeStream(this._audioTracks);
  final List<MediaStreamTrack> _audioTracks;

  @override
  List<MediaStreamTrack> getAudioTracks() => _audioTracks;

  @override
  List<MediaStreamTrack> getVideoTracks() => const [];

  @override
  List<MediaStreamTrack> getTracks() => _audioTracks;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingLocationSyncService extends LocationSyncService {
  _RecordingLocationSyncService()
      : super(
          localDb: LocalLocationDatabase(),
          repository: LocationRepository(),
          locationService: LocationService(),
        );

  int clearLocalCacheCalls = 0;

  @override
  Future<void> syncNativeState({
    required String pairId,
    required Future<String?> Function() getIdToken,
    VoidCallback? onChanged,
  }) async {}

  @override
  Future<void> stopTracking() async {}

  @override
  Future<void> clearLocalCache(String pairId) async {
    clearLocalCacheCalls++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Item 2: acceptIncomingCall failure stops media/services and marks call failed',
      () async {
    final signaling = LocalCallSignalingService();
    final webrtc = _FailingWebRtcService();
    final platform = _FakePlatformAudio();
    final controller = _FakeCallController(
      callSignalingService: signaling,
      webRtcService: webrtc,
      platformAudioService: platform,
      locationSyncService: _RecordingLocationSyncService(),
    );
    addTearDown(controller.dispose);

    await controller.signIn(
      email: 'alice@example.com',
      password: 'password123',
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    controller.togglePreviewPairing(asRole: PairRole.transmitter);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    final pair = controller.activePair!;
    await signaling.startCall(
      pairId: pair.pairId,
      callerUid: 'preview-partner',
      calleeUid: controller.user!.uid,
      callType: EchoCallType.voice,
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));

    final ok = await controller.acceptIncomingCall();
    expect(ok, isFalse);
    expect(controller.callState, EchoCallState.failed);
    expect(platform.stopAudioSessionCalls, greaterThanOrEqualTo(1));
    expect(webrtc.disposeSessionCalls, greaterThanOrEqualTo(1));

    final latestCall = await signaling.watchCurrentCall(pair.pairId).first;
    expect(latestCall?.callState, EchoCallState.failed);
  });

  test('Item 3: PartnerPingService.startListening returns Future and guards overlapping starts',
      () async {
    final fakeFs = FakeFirebaseFirestore();
    final platform = _FakePlatformAudio();
    final service = PartnerPingService(
      firestore: fakeFs,
      platformAudioService: platform,
    );
    addTearDown(service.stopListening);

    final f1 = service.startListening(
      pairId: 'pair_1',
      myUid: 'uid_a',
      partnerUid: 'uid_b',
      isAppForeground: () => true,
      onMyPrefChanged: (_) {},
      onPartnerPrefChanged: (_) {},
    );
    final f2 = service.startListening(
      pairId: 'pair_1',
      myUid: 'uid_a',
      partnerUid: 'uid_b',
      isAppForeground: () => true,
      onMyPrefChanged: (_) {},
      onPartnerPrefChanged: (_) {},
    );
    expect(f1, isA<Future<void>>());
    await Future.wait([f1, f2]);
  });

  test('Item 4: interruption recovery restores BOTH playback and mic, respecting mutes',
      () async {
    final webrtc = WebRtcAudioService(
      turnCredentialService: TurnCredentialService(),
    );
    final localTrack = _FakeTrack(enabled: true);
    final remoteTrack = _FakeTrack(enabled: true);
    webrtc.debugAttachStreams(
      local: _FakeStream([localTrack]),
      remote: _FakeStream([remoteTrack]),
    );

    webrtc.handleInterruptionBegan(isTransmitter: true);
    expect(localTrack.enabled, isFalse);
    expect(remoteTrack.enabled, isFalse);

    final resumed = await webrtc.handleInterruptionEnded(
      shouldResume: true,
      sessionReactivated: true,
      isTransmitter: true,
    );
    expect(resumed, isTrue);
    expect(localTrack.enabled, isTrue);
    expect(remoteTrack.enabled, isTrue);

    // Respect manual mute on local mic and local playback mute
    webrtc.setManualMicMuted(true);
    webrtc.setLocalPlaybackMuted(true);
    webrtc.handleInterruptionBegan(isTransmitter: true);
    await webrtc.handleInterruptionEnded(
      shouldResume: true,
      sessionReactivated: true,
      isTransmitter: true,
    );
    expect(localTrack.enabled, isFalse);
    expect(remoteTrack.enabled, isFalse);
  });

  test('Item 5: stale LiveAudioSession (past expiresAt) is not active', () {
    final stale = LiveAudioSession(
      sessionId: 's1',
      pairId: 'p1',
      transmitterUid: 'u1',
      listenerUid: 'u2',
      status: SessionStatus.connected,
      createdAt: DateTime.now().subtract(const Duration(hours: 13)),
      expiresAt: DateTime.now().subtract(const Duration(hours: 1)),
    );
    expect(stale.isActive, isFalse);
  });

  test('Item 6: ICE restart offer constraints keep receiving audio and video', () {
    final audioOnly = WebRtcAudioService.restartOfferConstraints(
      includeVideo: false,
    );
    expect(audioOnly['iceRestart'], isTrue);
    expect(audioOnly['offerToReceiveAudio'], isTrue);
    expect(audioOnly['offerToReceiveVideo'], isFalse);

    final withVideo = WebRtcAudioService.restartOfferConstraints(
      includeVideo: true,
    );
    expect(withVideo['iceRestart'], isTrue);
    expect(withVideo['offerToReceiveAudio'], isTrue);
    expect(withVideo['offerToReceiveVideo'], isTrue);
  });

  test('Item 8: signOut clears local cached location data', () async {
    final sync = _RecordingLocationSyncService();
    final controller = _FakeCallController(
      callSignalingService: LocalCallSignalingService(),
      webRtcService: WebRtcAudioService(
        turnCredentialService: TurnCredentialService(),
      ),
      platformAudioService: _FakePlatformAudio(),
      locationSyncService: sync,
    );
    addTearDown(controller.dispose);

    await controller.signIn(
      email: 'alice@example.com',
      password: 'password123',
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    controller.togglePreviewPairing(asRole: PairRole.listener);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    await controller.signOut();
    expect(sync.clearLocalCacheCalls, greaterThanOrEqualTo(1));
  });

  test('Item 5b: ring timeout marks unanswered incoming call as missed', () async {
    final signaling = LocalCallSignalingService();
    final platform = _FakePlatformAudio();
    final controller = AppController(
      authService: LocalPreviewAuthService(),
      pairingService: LocalPreviewPairingService(),
      webRtcService: WebRtcAudioService(
        turnCredentialService: TurnCredentialService(),
      ),
      platformAudioService: platform,
      callSignalingService: signaling,
      firebaseConfigured: false,
      ringTimeout: const Duration(milliseconds: 50),
    );
    addTearDown(controller.dispose);

    await controller.signIn(
      email: 'bob@example.com',
      password: 'password123',
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    controller.togglePreviewPairing(asRole: PairRole.listener);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    final pair = controller.activePair!;
    await signaling.startCall(
      pairId: pair.pairId,
      callerUid: 'preview-partner',
      calleeUid: controller.user!.uid,
      callType: EchoCallType.voice,
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(controller.callState, EchoCallState.incoming);

    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(controller.callState, EchoCallState.missed);
    final latestCall = await signaling.watchCurrentCall(pair.pairId).first;
    expect(latestCall?.callState, EchoCallState.missed);
  });
}
