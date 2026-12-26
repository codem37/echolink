import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:echolink/app/app_controller.dart';
import 'package:echolink/core/theme/app_theme.dart';
import 'package:echolink/features/workspace/voice_workspace_screen.dart';
import 'package:echolink/models/app_user.dart';
import 'package:echolink/models/pairing_models.dart';
import 'package:echolink/services/audio/partner_ping_service.dart';
import 'package:echolink/services/audio/platform_audio_service.dart';
import 'package:echolink/services/authentication/auth_service.dart';
import 'package:echolink/services/pairing/pairing_service.dart';
import 'package:echolink/services/webrtc/turn_credential_service.dart';
import 'package:echolink/services/webrtc/webrtc_audio_service.dart';

class _FakePingController extends AppController {
  _FakePingController()
      : super(
          authService: LocalPreviewAuthService(),
          pairingService: LocalPreviewPairingService(),
          webRtcService: WebRtcAudioService(
            turnCredentialService: TurnCredentialService(),
          ),
          platformAudioService: PlatformAudioService(),
          firebaseConfigured: false,
        );

  bool _allow = false;
  String? _status;

  @override
  AppUser? get user => const AppUser(
        uid: 'uid_a',
        email: 'a@example.com',
        displayName: 'Alice',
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
  bool get allowPartnerTones => _allow;

  @override
  String? get pingStatusMessage => _status;

  @override
  Future<void> setAllowPartnerTones(bool enabled) async {
    _allow = enabled;
    notifyListeners();
  }

  @override
  Future<void> sendPartnerTone() async {
    _status = 'Sent';
    notifyListeners();
  }
}

void main() {
  test('PingDeduplicator ignores stale (>30s) and duplicate pings', () {
    final dedup = PingDeduplicator();
    final now = DateTime.utc(2026, 12, 27, 1, 0, 30);

    // Fresh ping plays once
    expect(
      dedup.shouldProcess(
        pingId: 'p1',
        sentAt: now.subtract(const Duration(seconds: 5)),
        now: now,
      ),
      isTrue,
    );
    // Same pingId never plays twice
    expect(
      dedup.shouldProcess(
        pingId: 'p1',
        sentAt: now.subtract(const Duration(seconds: 5)),
        now: now,
      ),
      isFalse,
    );
    // Stale (>30s) ping is ignored
    expect(
      dedup.shouldProcess(
        pingId: 'p_old',
        sentAt: now.subtract(const Duration(seconds: 31)),
        now: now,
      ),
      isFalse,
    );

    // Wrong local phone clock (5 minutes behind server) still works when server offset is synced
    final wrongLocalClock = now.subtract(const Duration(minutes: 5));
    dedup.updateServerClockOffset(now, localNow: wrongLocalClock);
    expect(
      dedup.shouldProcess(
        pingId: 'p_skewed_ok',
        sentAt: now.subtract(const Duration(seconds: 5)),
        now: wrongLocalClock,
      ),
      isTrue,
    );
    expect(
      dedup.shouldProcess(
        pingId: 'p_skewed_old',
        sentAt: now.subtract(const Duration(seconds: 40)),
        now: wrongLocalClock,
      ),
      isFalse,
    );
  });

  testWidgets(
      'VoiceWorkspaceScreen renders Send tone and Allow partner tones (default off)',
      (WidgetTester tester) async {
    final controller = _FakePingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<AppController>.value(
        value: controller,
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const VoiceWorkspaceScreen(
            initialMode: VoiceWorkspaceMode.speak,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Send tone'), findsOneWidget);
    expect(controller.allowPartnerTones, isFalse);

    await tester.ensureVisible(find.text('Send tone'));
    await tester.tap(find.text('Send tone'));
    await tester.pump();

    expect(find.text('Sent'), findsOneWidget);
    expect(find.text('Heard'), findsNothing);

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Allow partner tones'), findsOneWidget);
  });

  test(
      'PartnerPingService.startListening survives repeated calls without cancelling new listeners',
      () async {
    final fakeFs = FakeFirebaseFirestore();
    final service = PartnerPingService(
      firestore: fakeFs,
      platformAudioService: PlatformAudioService(),
    );
    addTearDown(service.stopListening);

    final partnerPrefEvents = <bool>[];
    void start() {
      service.startListening(
        pairId: 'pair_1',
        myUid: 'uid_a',
        partnerUid: 'uid_b',
        isAppForeground: () => true,
        onMyPrefChanged: (_) {},
        onPartnerPrefChanged: partnerPrefEvents.add,
      );
    }

    // Call startListening twice back-to-back (regression: unawaited stopListening
    // previously cancelled the second call's subscriptions).
    start();
    start();

    await fakeFs
        .collection('pairs')
        .doc('pair_1')
        .collection('pingPrefs')
        .doc('uid_b')
        .set({'allowPartnerTones': true});

    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(partnerPrefEvents, contains(true));
  });
}
