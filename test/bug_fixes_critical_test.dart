import 'dart:async';

import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:echolink/app/app_controller.dart';
import 'package:echolink/features/location/local_location_database.dart';
import 'package:echolink/features/location/location_repository.dart';
import 'package:echolink/features/location/location_service.dart';
import 'package:echolink/features/location/location_sync_service.dart';
import 'package:echolink/models/app_user.dart';
import 'package:echolink/models/pairing_models.dart';
import 'package:echolink/models/session_models.dart';
import 'package:echolink/services/audio/microphone_consent_service.dart';
import 'package:echolink/services/audio/partner_ping_service.dart';
import 'package:echolink/services/audio/platform_audio_service.dart';
import 'package:echolink/services/authentication/auth_service.dart';
import 'package:echolink/services/calls/call_signaling_service.dart';
import 'package:echolink/services/pairing/pairing_service.dart';
import 'package:echolink/services/webrtc/turn_credential_service.dart';
import 'package:echolink/services/webrtc/webrtc_audio_service.dart';

class _FakeAuthService extends LocalPreviewAuthService {
  final _ctrl = StreamController<AppUser?>.broadcast();
  AppUser? _current;

  @override
  AppUser? get currentUser => _current;

  @override
  Stream<AppUser?> get authStateChanges => _ctrl.stream;

  void emitUser(AppUser? u) {
    _current = u;
    _ctrl.add(u);
  }

  Future<void> dispose() => _ctrl.close();
}

class _FakePairingService extends FirestorePairingService {
  _FakePairingService(FakeFirebaseFirestore firestore)
      : super(firestore: firestore);

  final _ctrl = StreamController<PairConnection?>.broadcast();

  @override
  Stream<PairConnection?> watchActivePair(String uid) => _ctrl.stream;

  void emitPair(PairConnection? pair) => _ctrl.add(pair);

  Future<void> dispose() => _ctrl.close();
}

class _FakeWebRtcService extends WebRtcAudioService {
  _FakeWebRtcService() : super(turnCredentialService: TurnCredentialService());

  final _diagCtrl = StreamController<ConnectionDiagnostics>.broadcast();
  int stopTransmitterCalls = 0;
  int disconnectListenerCalls = 0;
  int disposeSessionCalls = 0;

  @override
  Stream<ConnectionDiagnostics> get diagnosticsStream => _diagCtrl.stream;

  @override
  Stream<LiveAudioSession?> watchPairSession(String pairId) =>
      const Stream.empty();

  void emitDiag(ConnectionDiagnostics d) => _diagCtrl.add(d);

  @override
  Future<String> startTransmitterSession({
    required PairConnection pair,
    required String transmitterUid,
    bool forceRelay = false,
    bool includeVideo = false,
    String? callId,
  }) async {
    return pair.pairId;
  }

  @override
  Future<void> stopTransmitterSession(
    String? sessionId, {
    String? stopReason,
  }) async {
    stopTransmitterCalls++;
  }

  @override
  Future<void> disconnectListener(String? sessionId) async {
    disconnectListenerCalls++;
  }

  @override
  Future<void> disposeSession() async {
    disposeSessionCalls++;
  }

  Future<void> dispose() async {
    await _diagCtrl.close();
  }
}

class _FakePlatformAudio extends PlatformAudioService {
  int stopAudioSessionCalls = 0;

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
}

class _FakeLocationSyncService extends LocationSyncService {
  _FakeLocationSyncService()
      : super(
          locationService: LocationService(),
          localDb: LocalLocationDatabase(),
          repository: LocationRepository(
            baseUrlOverride: 'https://example.com',
          ),
        );

  final List<String> clearedPairIds = [];

  @override
  Future<void> syncNativeState({
    required String pairId,
    required Future<String?> Function() getIdToken,
    void Function()? onChanged,
  }) async {}

  Future<void> stopSharing() async {}

  @override
  Future<void> clearLocalCache(String pairId) async {
    clearedPairIds.add(pairId);
  }
}

class _FakePartnerPingService extends PartnerPingService {
  _FakePartnerPingService({required super.firestore});

  final List<String> deletedTokenPairs = [];

  @override
  Future<void> startListening({
    required String pairId,
    required String myUid,
    required String partnerUid,
    required bool Function() isAppForeground,
    required void Function(bool enabled) onMyPrefChanged,
    required void Function(bool enabled) onPartnerPrefChanged,
  }) async {}

  @override
  Future<void> stopListening() async {}

  @override
  Future<void> registerPushToken({
    required String pairId,
    required String uid,
    bool forceApnsRetry = false,
  }) async {}

  @override
  Future<void> deletePushToken({
    required String pairId,
    required String uid,
  }) async {
    deletedTokenPairs.add(pairId);
  }
}

ConnectionDiagnostics _diag(WebRtcConnectionPhase phase) =>
    ConnectionDiagnostics(
      phase: phase,
      iceState: 'new',
      signalingState: 'stable',
      peerState: 'new',
      usingTurnRelay: false,
      relayOnlyMode: false,
      turnServersCount: 0,
      bluetoothRouteActive: false,
      backgroundServiceActive: false,
    );

Future<void> _pump() => Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const userA = AppUser(
    uid: 'uid-a',
    email: 'a@example.com',
    displayName: 'Alice',
  );
  final pair = PairConnection(
    pairId: 'pair-1',
    transmitterUid: 'uid-a',
    transmitterName: 'Alice',
    listenerUid: 'uid-b',
    listenerName: 'Bob',
    memberUids: const ['uid-a', 'uid-b'],
    createdAt: DateTime(2026, 1, 1),
    status: 'active',
  );

  test('Bug 1: diagnostics connected does not promote incoming call to connected',
      () async {
    final fs = FakeFirebaseFirestore();
    final auth = _FakeAuthService();
    final pairing = _FakePairingService(fs);
    final webrtc = _FakeWebRtcService();
    final audio = _FakePlatformAudio();
    final loc = _FakeLocationSyncService();
    final ping = _FakePartnerPingService(firestore: fs);
    final calls = FirestoreCallSignalingService(firestore: fs);

    final ctrl = AppController(
      authService: auth,
      pairingService: pairing,
      webRtcService: webrtc,
      platformAudioService: audio,
      locationSyncService: loc,
      callSignalingService: calls,
      partnerPingService: ping,
      microphoneConsentService: FirestoreMicrophoneConsentService(firestore: fs),
      firebaseConfigured: true,
    );

    auth.emitUser(userA);
    await _pump();
    pairing.emitPair(pair);
    await _pump();

    await calls.startCall(
      pairId: pair.pairId,
      callerUid: 'uid-b',
      calleeUid: 'uid-a',
      callType: EchoCallType.voice,
    );
    await _pump();
    expect(ctrl.callState, EchoCallState.incoming);

    webrtc.emitDiag(_diag(WebRtcConnectionPhase.connected));
    await _pump();

    expect(ctrl.callState, EchoCallState.incoming);

    ctrl.dispose();
    await webrtc.dispose();
    await pairing.dispose();
    await auth.dispose();
  });

  test('Bug 3: failed WebRTC phase gives 15s grace for ICE restart before failing call',
      () async {
    final fs = FakeFirebaseFirestore();
    final auth = _FakeAuthService();
    final pairing = _FakePairingService(fs);
    final webrtc = _FakeWebRtcService();
    final audio = _FakePlatformAudio();
    final loc = _FakeLocationSyncService();
    final ping = _FakePartnerPingService(firestore: fs);
    final calls = FirestoreCallSignalingService(firestore: fs);

    final ctrl = AppController(
      authService: auth,
      pairingService: pairing,
      webRtcService: webrtc,
      platformAudioService: audio,
      locationSyncService: loc,
      callSignalingService: calls,
      partnerPingService: ping,
      microphoneConsentService: FirestoreMicrophoneConsentService(firestore: fs),
      firebaseConfigured: true,
    );

    auth.emitUser(userA);
    await _pump();
    pairing.emitPair(pair);
    await _pump();

    await calls.startCall(
      pairId: pair.pairId,
      callerUid: 'uid-b',
      calleeUid: 'uid-a',
      callType: EchoCallType.voice,
    );
    await _pump();
    await ctrl.acceptIncomingCall();
    await _pump();

    webrtc.emitDiag(_diag(WebRtcConnectionPhase.connected));
    await _pump();
    expect(ctrl.callState, EchoCallState.connected);

    webrtc.emitDiag(_diag(WebRtcConnectionPhase.failed));
    await _pump();
    expect(ctrl.callState, isNot(EchoCallState.failed));

    ctrl.dispose();
    await webrtc.dispose();
    await pairing.dispose();
    await auth.dispose();
  });

  test('Bug 4: caller ring timer stops when call document transitions to connecting',
      () async {
    final fs = FakeFirebaseFirestore();
    final auth = _FakeAuthService();
    final pairing = _FakePairingService(fs);
    final webrtc = _FakeWebRtcService();
    final audio = _FakePlatformAudio();
    final loc = _FakeLocationSyncService();
    final ping = _FakePartnerPingService(firestore: fs);
    final calls = FirestoreCallSignalingService(firestore: fs);

    final ctrl = AppController(
      authService: auth,
      pairingService: pairing,
      webRtcService: webrtc,
      platformAudioService: audio,
      locationSyncService: loc,
      callSignalingService: calls,
      partnerPingService: ping,
      microphoneConsentService: FirestoreMicrophoneConsentService(firestore: fs),
      firebaseConfigured: true,
      ringTimeout: const Duration(milliseconds: 80),
    );

    auth.emitUser(userA);
    await _pump();
    pairing.emitPair(pair);
    await _pump();

    await ctrl.startVoiceCall();
    expect(ctrl.callState, EchoCallState.ringing);

    await calls.updateCallState(
      pairId: pair.pairId,
      callState: EchoCallState.connecting,
    );
    await Future<void>.delayed(const Duration(milliseconds: 140));

    expect(ctrl.callState, isNot(EchoCallState.missed));

    ctrl.dispose();
    await webrtc.dispose();
    await pairing.dispose();
    await auth.dispose();
  });

  test('Bug 5: rejecting incoming call does not stop existing live sharing',
      () async {
    final fs = FakeFirebaseFirestore();
    final auth = _FakeAuthService();
    final pairing = _FakePairingService(fs);
    final webrtc = _FakeWebRtcService();
    final audio = _FakePlatformAudio();
    final loc = _FakeLocationSyncService();
    final ping = _FakePartnerPingService(firestore: fs);
    final calls = FirestoreCallSignalingService(firestore: fs);

    final ctrl = AppController(
      authService: auth,
      pairingService: pairing,
      webRtcService: webrtc,
      platformAudioService: audio,
      locationSyncService: loc,
      callSignalingService: calls,
      partnerPingService: ping,
      microphoneConsentService: FirestoreMicrophoneConsentService(firestore: fs),
      firebaseConfigured: true,
    );

    auth.emitUser(userA);
    await _pump();
    pairing.emitPair(pair);
    await _pump();

    await ctrl.startSharing();
    expect(ctrl.isSharing, isTrue);

    await calls.startCall(
      pairId: pair.pairId,
      callerUid: 'uid-b',
      calleeUid: 'uid-a',
      callType: EchoCallType.voice,
    );
    await _pump();
    expect(ctrl.callState, EchoCallState.incoming);

    await ctrl.rejectIncomingCall();
    await _pump();

    expect(ctrl.isSharing, isTrue);
    expect(webrtc.stopTransmitterCalls, 0);
    expect(audio.stopAudioSessionCalls, 0);

    ctrl.dispose();
    await webrtc.dispose();
    await pairing.dispose();
    await auth.dispose();
  });

  test('Bug 6: unpairing clears location cache and push token using previous pair',
      () async {
    final fs = FakeFirebaseFirestore();
    final auth = _FakeAuthService();
    final pairing = _FakePairingService(fs);
    final webrtc = _FakeWebRtcService();
    final audio = _FakePlatformAudio();
    final loc = _FakeLocationSyncService();
    final ping = _FakePartnerPingService(firestore: fs);
    final calls = FirestoreCallSignalingService(firestore: fs);

    final ctrl = AppController(
      authService: auth,
      pairingService: pairing,
      webRtcService: webrtc,
      platformAudioService: audio,
      locationSyncService: loc,
      callSignalingService: calls,
      partnerPingService: ping,
      microphoneConsentService: FirestoreMicrophoneConsentService(firestore: fs),
      firebaseConfigured: true,
    );

    auth.emitUser(userA);
    await _pump();
    pairing.emitPair(pair);
    await _pump();

    pairing.emitPair(null);
    await _pump();

    expect(loc.clearedPairIds, contains('pair-1'));
    expect(ping.deletedTokenPairs, contains('pair-1'));

    ctrl.dispose();
    await webrtc.dispose();
    await pairing.dispose();
    await auth.dispose();
  });
}
