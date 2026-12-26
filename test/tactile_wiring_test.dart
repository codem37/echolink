import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:echolink/app/app_controller.dart';
import 'package:echolink/core/theme/app_theme.dart';
import 'package:echolink/features/location/local_location_database.dart';
import 'package:echolink/features/location/location_model.dart';
import 'package:echolink/features/location/location_repository.dart';
import 'package:echolink/features/location/location_service.dart';
import 'package:echolink/features/location/location_sync_service.dart';
import 'package:echolink/features/workspace/listen_mode_panel.dart';
import 'package:echolink/features/workspace/voice_workspace_screen.dart';
import 'package:echolink/models/app_user.dart';
import 'package:echolink/models/pairing_models.dart';
import 'package:echolink/services/audio/platform_audio_service.dart';
import 'package:echolink/services/authentication/auth_service.dart';
import 'package:echolink/services/pairing/pairing_service.dart';
import 'package:echolink/services/webrtc/turn_credential_service.dart';
import 'package:echolink/services/webrtc/webrtc_audio_service.dart';

class _FakeWiringController extends AppController {
  _FakeWiringController()
      : super(
          authService: LocalPreviewAuthService(),
          pairingService: LocalPreviewPairingService(),
          webRtcService: WebRtcAudioService(
            turnCredentialService: TurnCredentialService(),
          ),
          platformAudioService: PlatformAudioService(),
          firebaseConfigured: false,
        );

  final bool _listening = true;
  bool _talkingBack = false;
  bool _micMuted = false;
  bool _localMuted = false;
  String? _err = 'Test error banner';
  final String? _locErr = 'GPS signal lost';
  final D1QuotaStatus _quota = const D1QuotaStatus(
    dailyWriteLimit: 100000,
    accountRowsWrittenToday: 4200,
    remainingDailyWrites: 95800,
    databaseSizeBytes: 1024,
    storageLimitBytes: 500000000,
    writeUsagePct: 4.2,
    warningLevel: 'normal',
    historyUploadsAllowed: true,
  );

  int enableTwoWayMicCalls = 0;
  int disableTwoWayMicCalls = 0;
  int toggleMyMicMuteCalls = 0;
  int toggleLocalMuteCalls = 0;
  int clearMessagesCalls = 0;

  @override
  AppUser? get user => const AppUser(
        uid: 'uid_b',
        email: 'b@example.com',
        displayName: 'Bob',
      );

  @override
  PairConnection? get activePair => PairConnection(
        pairId: 'pair_1',
        memberUids: const ['uid_a', 'uid_b'],
        transmitterUid: 'uid_a',
        listenerUid: 'uid_b',
        transmitterName: 'Alice',
        listenerName: 'Bob',
        status: 'active',
        createdAt: DateTime.utc(2026, 1, 1),
      );

  @override
  PairRole? get currentRole => PairRole.listener;

  @override
  bool get isListening => _listening;

  @override
  bool get isTwoWayMicActive => _talkingBack;

  @override
  bool get isMyMicMuted => _micMuted;

  @override
  bool get isLocalMuted => _localMuted;

  @override
  String? get errorMessage => _err;

  @override
  String? get locationError => _locErr;

  @override
  D1QuotaStatus? get d1QuotaStatus => _quota;

  @override
  Future<bool> enableTwoWayMic() async {
    enableTwoWayMicCalls++;
    _talkingBack = true;
    notifyListeners();
    return true;
  }

  @override
  Future<void> disableTwoWayMic() async {
    disableTwoWayMicCalls++;
    _talkingBack = false;
    notifyListeners();
  }

  @override
  void toggleMyMicMute() {
    toggleMyMicMuteCalls++;
    _micMuted = !_micMuted;
    notifyListeners();
  }

  @override
  void toggleLocalMute() {
    toggleLocalMuteCalls++;
    _localMuted = !_localMuted;
    notifyListeners();
  }

  @override
  void clearMessages() {
    clearMessagesCalls++;
    _err = null;
    notifyListeners();
  }
}

class _FakePlatformAudioService extends PlatformAudioService {
  @override
  Future<EchoPermissionStatus> checkPermissions() async {
    return const EchoPermissionStatus(
      microphoneGranted: true,
      notificationsGranted: true,
      bluetoothGranted: true,
      cameraGranted: true,
    );
  }
}

class _StaleStreamAuthService implements AuthService {
  final _streamController = StreamController<AppUser?>.broadcast();
  AppUser? _current;

  @override
  Stream<AppUser?> get authStateChanges => _streamController.stream;

  @override
  AppUser? get currentUser => _current;

  @override
  bool get isFirebaseBacked => false;

  @override
  Future<AppUser> registerWithEmail({
    required String email,
    required String password,
    required String displayName,
  }) async {
    // Simulate FirebaseAuth emitting authStateChanges before updateDisplayName.
    final fallback = AppUser(
      uid: 'uid_reg_1',
      email: email,
      displayName: email.split('@').first,
    );
    _current = fallback;
    _streamController.add(fallback);
    await Future<void>.delayed(Duration.zero);

    final updated = AppUser(
      uid: 'uid_reg_1',
      email: email,
      displayName: displayName,
    );
    _current = updated;
    return updated;
  }

  @override
  Future<AppUser> signInWithEmail({
    required String email,
    required String password,
  }) async {
    throw UnimplementedError();
  }

  @override
  Future<void> sendPasswordResetEmail(String email) async {}

  @override
  Future<String?> getIdToken() async => 'fake-token';

  @override
  Future<void> signOut() async {
    _current = null;
    _streamController.add(null);
  }
}

class _FailingDeleteSyncService extends LocationSyncService {
  _FailingDeleteSyncService()
      : super(
          localDb: LocalLocationDatabase(),
          repository: LocationRepository(),
          locationService: LocationService(),
        );

  @override
  String? get lastError => 'Server D1 delete failed (HTTP 500)';

  @override
  Future<void> syncNativeState({
    required String pairId,
    required Future<String?> Function() getIdToken,
    VoidCallback? onChanged,
  }) async {}

  @override
  Future<void> stopTracking() async {}

  @override
  Future<bool> deleteAllPairLocationData({
    required String pairId,
    required Future<String?> Function() getIdToken,
  }) async {
    return false;
  }
}

void main() {
  testWidgets(
      'ListenModePanel supports Talk Back, Stop Talking, Mute Mic, and speaker playback mute',
      (WidgetTester tester) async {
    final controller = _FakeWiringController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<AppController>.value(
        value: controller,
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const Scaffold(
            body: SingleChildScrollView(
              child: ListenModePanel(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byTooltip('Mute playback'), findsOneWidget);
    await tester.tap(find.byTooltip('Mute playback'));
    await tester.pump();
    expect(controller.toggleLocalMuteCalls, 1);
    expect(find.byTooltip('Unmute playback'), findsOneWidget);

    expect(find.text('Talk Back'), findsOneWidget);
    expect(find.text('Mute Mic'), findsNothing);

    await tester.tap(find.text('Talk Back'));
    await tester.pump();
    expect(controller.enableTwoWayMicCalls, 1);
    expect(find.text('Stop Talking'), findsOneWidget);
    expect(find.text('Mute Mic'), findsOneWidget);

    await tester.tap(find.text('Mute Mic'));
    await tester.pump();
    expect(controller.toggleMyMicMuteCalls, 1);
    expect(find.text('Unmute Mic'), findsOneWidget);

    await tester.tap(find.text('Stop Talking'));
    await tester.pump();
    expect(controller.disableTwoWayMicCalls, 1);
    expect(find.text('Talk Back'), findsOneWidget);
  });

  testWidgets(
      'VoiceWorkspaceScreen shows dismissible errorMessage on Map and Settings, plus locationError and D1 quota on Map',
      (WidgetTester tester) async {
    final controller = _FakeWiringController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<AppController>.value(
        value: controller,
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const VoiceWorkspaceScreen(
            initialMode: VoiceWorkspaceMode.listen,
            initialTabIndex: 1,
          ),
        ),
      ),
    );
    await tester.pump();

    // Map tab shows dismissible errorMessage, locationError, and d1QuotaStatus
    expect(find.text('Test error banner'), findsOneWidget);
    expect(find.text('GPS signal lost'), findsOneWidget);
    expect(find.textContaining('D1 quota: 4200/100000 writes'), findsOneWidget);

    // Switch to Settings tab and verify errorMessage is visible & dismissible
    await tester.tap(find.text('Settings'));
    await tester.pump();

    expect(find.text('Test error banner'), findsOneWidget);
    await tester.tap(find.byTooltip('Dismiss error'));
    await tester.pump();

    expect(controller.clearMessagesCalls, 1);
    expect(find.text('Test error banner'), findsNothing);
    expect(find.text('Delete Location History'), findsOneWidget);
  });

  test('deleteLocationHistory reports error when server delete returns false',
      () async {
    final controller = AppController(
      authService: LocalPreviewAuthService(),
      pairingService: LocalPreviewPairingService(),
      webRtcService: WebRtcAudioService(
        turnCredentialService: TurnCredentialService(),
      ),
      platformAudioService: _FakePlatformAudioService(),
      firebaseConfigured: false,
      locationSyncService: _FailingDeleteSyncService(),
    );
    addTearDown(controller.dispose);

    await controller.signIn(
      email: 'alice@example.com',
      password: 'password123',
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    controller.togglePreviewPairing(asRole: PairRole.listener);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(controller.activePair, isNotNull);

    final ok = await controller.deleteLocationHistory();
    expect(ok, isFalse);
    expect(controller.errorMessage, 'Server D1 delete failed (HTTP 500)');
    expect(controller.infoMessage, isNull);
  });

  test('deleteLocationHistory is restricted to listener role', () async {
    final controller = AppController(
      authService: LocalPreviewAuthService(),
      pairingService: LocalPreviewPairingService(),
      webRtcService: WebRtcAudioService(
        turnCredentialService: TurnCredentialService(),
      ),
      platformAudioService: _FakePlatformAudioService(),
      firebaseConfigured: false,
      locationSyncService: _FailingDeleteSyncService(),
    );
    addTearDown(controller.dispose);

    await controller.signIn(
      email: 'alice@example.com',
      password: 'password123',
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    controller.togglePreviewPairing(asRole: PairRole.transmitter);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    final ok = await controller.deleteLocationHistory();
    expect(ok, isFalse);
    expect(
      controller.errorMessage,
      'Only Person B (Listener) can delete location history.',
    );
  });

  test(
      'register preserves displayName from registerWithEmail and createPairingInvite uses it',
      () async {
    final auth = _StaleStreamAuthService();
    final controller = AppController(
      authService: auth,
      pairingService: LocalPreviewPairingService(),
      webRtcService: WebRtcAudioService(
        turnCredentialService: TurnCredentialService(),
      ),
      platformAudioService: _FakePlatformAudioService(),
      firebaseConfigured: false,
      locationSyncService: _FailingDeleteSyncService(),
    );
    addTearDown(controller.dispose);

    final ok = await controller.register(
      email: 'manohar1003@example.com',
      password: 'password123',
      displayName: 'Manohar',
    );
    expect(ok, isTrue);
    expect(controller.user?.displayName, 'Manohar');

    final invite = await controller.createPairingInvite(
      myRole: PairRole.transmitter,
    );
    expect(invite, isNotNull);
    expect(invite!.creatorName, 'Manohar');
  });
}
