import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:echolink/app/app_controller.dart';
import 'package:echolink/features/location/local_location_database.dart';
import 'package:echolink/features/location/location_repository.dart';
import 'package:echolink/features/location/location_service.dart';
import 'package:echolink/features/location/location_sync_service.dart';
import 'package:echolink/features/workspace/voice_workspace_screen.dart';
import 'package:echolink/models/app_user.dart';
import 'package:echolink/models/microphone_consent.dart';
import 'package:echolink/models/pairing_models.dart';
import 'package:echolink/models/session_models.dart';
import 'package:echolink/services/audio/microphone_consent_service.dart';
import 'package:echolink/services/audio/platform_audio_service.dart';
import 'package:echolink/services/authentication/auth_service.dart';
import 'package:echolink/services/pairing/pairing_service.dart';
import 'package:echolink/services/webrtc/webrtc_audio_service.dart';

class _FakePlatformAudioService extends PlatformAudioService {
  bool micGranted = true;
  bool stopCalled = false;

  @override
  Future<EchoPermissionStatus> checkPermissions() async {
    return EchoPermissionStatus(
      microphoneGranted: micGranted,
      notificationsGranted: true,
      bluetoothGranted: true,
    );
  }

  @override
  Future<bool> requestMicrophonePermission() async => micGranted;

  @override
  Future<bool> startTransmitterBackgroundSession({
    required String partnerName,
  }) async =>
      true;

  @override
  Future<bool> startListenerAudioSession() async => true;

  @override
  Future<void> stopAudioSession() async {
    stopCalled = true;
  }
}

class _FakeWebRtcAudioService extends WebRtcAudioService {
  bool manualMicMuted = false;
  bool localPlaybackMuted = false;
  bool stopTransmitterCalled = false;
  bool activeLocalTrack = false;

  @override
  bool get hasActiveLocalAudioTrack => activeLocalTrack && !manualMicMuted;

  @override
  Stream<LiveAudioSession?> watchPairSession(String pairId) =>
      const Stream<LiveAudioSession?>.empty();

  @override
  void setManualMicMuted(bool muted) {
    manualMicMuted = muted;
  }

  @override
  void setLocalPlaybackMuted(bool muted) {
    localPlaybackMuted = muted;
  }

  @override
  Future<void> stopTransmitterSession(
    String? pairId, {
    String? stopReason,
  }) async {
    stopTransmitterCalled = true;
  }
}

class _FakeLocationSyncService extends LocationSyncService {
  _FakeLocationSyncService()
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

class _FakeDashboardController extends AppController {
  _FakeDashboardController()
      : super(
          authService: LocalPreviewAuthService(),
          pairingService: LocalPreviewPairingService(),
          webRtcService: _FakeWebRtcAudioService(),
          platformAudioService: _FakePlatformAudioService(),
          microphoneConsentService: LocalMicrophoneConsentService(),
          locationSyncService: _FakeLocationSyncService(),
          firebaseConfigured: false,
        );

  final AppUser _fakeUser = const AppUser(
    uid: 'uid_a',
    email: 'a@example.com',
    displayName: 'User A',
  );

  final PairConnection _fakePair = PairConnection(
    pairId: 'pair_1',
    memberUids: const ['uid_a', 'uid_b'],
    transmitterUid: 'uid_a',
    listenerUid: 'uid_b',
    transmitterName: 'User A',
    listenerName: 'User B',
    status: 'active',
    createdAt: DateTime.utc(2026, 12, 26),
  );

  @override
  AppUser? get user => _fakeUser;

  @override
  PairConnection? get activePair => _fakePair;

  @override
  UserMicrophoneConsent? get myMicrophoneConsent => const UserMicrophoneConsent(
        uid: 'uid_a',
        pairId: 'pair_1',
        microphoneConsentEnabled: true,
        microphoneSystemPermissionGranted: true,
        microphoneServiceActive: false,
        microphoneStreamActive: false,
      );

  @override
  UserMicrophoneConsent? get partnerMicrophoneConsent =>
      const UserMicrophoneConsent(
        uid: 'uid_b',
        pairId: 'pair_1',
        microphoneConsentEnabled: true,
        microphoneSystemPermissionGranted: true,
        microphoneServiceActive: false,
        microphoneStreamActive: false,
      );
}

void main() {
  test('UserMicrophoneConsent tracks all required fields and serializes cleanly',
      () {
    final now = DateTime.utc(2026, 12, 26, 9, 0, 0);
    final consent = UserMicrophoneConsent(
      uid: 'uid_a',
      pairId: 'pair_1',
      microphoneConsentEnabled: true,
      microphoneSystemPermissionGranted: true,
      microphoneServiceActive: true,
      microphoneStreamActive: false,
      microphoneLastActiveAt: now,
      microphoneConsentUpdatedAt: now,
    );

    final restored = UserMicrophoneConsent.fromMap(consent.toMap());
    expect(restored.uid, 'uid_a');
    expect(restored.pairId, 'pair_1');
    expect(restored.microphoneConsentEnabled, isTrue);
    expect(restored.microphoneSystemPermissionGranted, isTrue);
    expect(restored.microphoneServiceActive, isTrue);
    expect(restored.microphoneStreamActive, isFalse);
    expect(restored.microphoneLastActiveAt, now);
    expect(restored.microphoneConsentUpdatedAt, now);
  });

  test('LocalMicrophoneConsentService enforces consent before session requests',
      () async {
    final service = LocalMicrophoneConsentService();
    await service.upsertConsent(
      const UserMicrophoneConsent(
        uid: 'uid_b',
        pairId: 'pair_1',
        microphoneConsentEnabled: false,
        microphoneSystemPermissionGranted: true,
        microphoneServiceActive: false,
        microphoneStreamActive: false,
      ),
    );

    expect(
      () => service.requestSession(
        pairId: 'pair_1',
        requesterUid: 'uid_a',
        targetUid: 'uid_b',
      ),
      throwsStateError,
    );

    await service.upsertConsent(
      const UserMicrophoneConsent(
        uid: 'uid_b',
        pairId: 'pair_1',
        microphoneConsentEnabled: true,
        microphoneSystemPermissionGranted: true,
        microphoneServiceActive: false,
        microphoneStreamActive: false,
      ),
    );

    await service.requestSession(
      pairId: 'pair_1',
      requesterUid: 'uid_a',
      targetUid: 'uid_b',
    );
    final pending = await service
        .watchPendingRequests(pairId: 'pair_1', targetUid: 'uid_b')
        .first;
    expect(pending.length, 1);
    expect(pending.first.requesterUid, 'uid_a');
  });

  test('AppController bilateral consent persists and revocation stops mic immediately',
      () async {
    final auth = LocalPreviewAuthService();
    final pairing = LocalPreviewPairingService();
    final consentService = LocalMicrophoneConsentService();
    final fakeAudio = _FakePlatformAudioService();
    final fakeWebRtc = _FakeWebRtcAudioService();

    final controller = AppController(
      authService: auth,
      pairingService: pairing,
      webRtcService: fakeWebRtc,
      platformAudioService: fakeAudio,
      microphoneConsentService: consentService,
      locationSyncService: _FakeLocationSyncService(),
      firebaseConfigured: false,
    );

    await controller.signIn(email: 'a@example.com', password: 'password123');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final invite = await controller.createPairingInvite(myRole: PairRole.transmitter);
    expect(invite, isNotNull);
    await pairing.acceptInvite(
      inviteCode: invite!.inviteCode,
      accepter: const AppUser(
        uid: 'partner_b',
        email: 'b@example.com',
        displayName: 'Partner B',
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final enabledOk = await controller.setStandingMicrophoneConsent(true);
    expect(enabledOk, isTrue);
    expect(controller.myMicrophoneConsent?.microphoneConsentEnabled, isTrue);

    // Independent mute toggles do not affect the opposite audio direction.
    controller.toggleMyMicMute();
    expect(controller.isMyMicMuted, isTrue);
    expect(controller.isLocalMuted, isFalse);
    expect(fakeWebRtc.manualMicMuted, isTrue);
    expect(fakeWebRtc.localPlaybackMuted, isFalse);

    controller.toggleLocalMute();
    expect(controller.isLocalMuted, isTrue);
    expect(fakeWebRtc.localPlaybackMuted, isTrue);

    // Revoking standing consent resets service/stream active flags immediately.
    final revokedOk = await controller.setStandingMicrophoneConsent(false);
    expect(revokedOk, isTrue);
    expect(controller.myMicrophoneConsent?.microphoneConsentEnabled, isFalse);
    expect(controller.myMicrophoneConsent?.microphoneServiceActive, isFalse);
    expect(controller.myMicrophoneConsent?.microphoneStreamActive, isFalse);
    expect(controller.isMicCapturing, isFalse);

    // Remote partner revocation notifies the user immediately.
    final pair = controller.activePair!;
    final partnerUid = pair.partnerUidForUid(controller.user!.uid);
    await consentService.upsertConsent(
      UserMicrophoneConsent(
        uid: partnerUid,
        pairId: pair.pairId,
        microphoneConsentEnabled: true,
        microphoneSystemPermissionGranted: true,
        microphoneServiceActive: false,
        microphoneStreamActive: false,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));
    await consentService.upsertConsent(
      UserMicrophoneConsent(
        uid: partnerUid,
        pairId: pair.pairId,
        microphoneConsentEnabled: false,
        microphoneSystemPermissionGranted: true,
        microphoneServiceActive: false,
        microphoneStreamActive: false,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(controller.partnerMicrophoneConsent?.microphoneConsentEnabled, isFalse);
    expect(controller.infoMessage, contains('revoked microphone consent'));

    controller.dispose();
  });

  testWidgets('Dashboards render Standing Microphone Consent card without overflow',
      (WidgetTester tester) async {
    final controller = _FakeDashboardController();

    await tester.pumpWidget(
      ChangeNotifierProvider<AppController>.value(
        value: controller,
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: const VoiceWorkspaceScreen(
            initialMode: VoiceWorkspaceMode.speak,
            initialTabIndex: 2,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Standing Microphone Consent'), findsOneWidget);
    expect(find.text('Allow Partner Voice Requests'), findsOneWidget);
    expect(find.text('Request Session'), findsOneWidget);

    await tester.pumpWidget(
      ChangeNotifierProvider<AppController>.value(
        value: controller,
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: const VoiceWorkspaceScreen(
            initialMode: VoiceWorkspaceMode.listen,
            initialTabIndex: 2,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Standing Microphone Consent'), findsOneWidget);
    expect(tester.takeException(), isNull);

    controller.dispose();
  });
}
