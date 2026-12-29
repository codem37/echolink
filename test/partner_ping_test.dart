import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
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
          theme: AppTheme.theme,
          home: const VoiceWorkspaceScreen(),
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

  test('PartnerPingService registers, refreshes, and deletes push tokens for Android and iOS (with APNs wait)', () async {
    final fakeFs = FakeFirebaseFirestore();
    final refreshCtrl = StreamController<String>.broadcast();
    addTearDown(refreshCtrl.close);

    // 1. Android token registration, refresh, and deletion
    final androidService = PartnerPingService(
      firestore: fakeFs,
      platformAudioService: PlatformAudioService(),
      platformOverride: 'android',
      ensureNotificationsInit: () async {},
      getFcmToken: () async => 'fcm_android_1',
      onTokenRefreshStream: refreshCtrl.stream,
    );
    await androidService.registerPushToken(pairId: 'pair_1', uid: 'uid_a');

    var snap = await fakeFs
        .collection('pairs')
        .doc('pair_1')
        .collection('pushTokens')
        .doc('uid_a')
        .get();
    expect(snap.data()?['token'], 'fcm_android_1');
    expect(snap.data()?['platform'], 'android');

    refreshCtrl.add('fcm_android_2');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    snap = await fakeFs
        .collection('pairs')
        .doc('pair_1')
        .collection('pushTokens')
        .doc('uid_a')
        .get();
    expect(snap.data()?['token'], 'fcm_android_2');

    await androidService.deletePushToken(pairId: 'pair_1', uid: 'uid_a');
    snap = await fakeFs
        .collection('pairs')
        .doc('pair_1')
        .collection('pushTokens')
        .doc('uid_a')
        .get();
    expect(snap.exists, isFalse);

    // 2. iOS waits for APNs token; skips if APNs is null, saves 'ios' once APNs is present
    var fcmRequested = false;
    final iosNoApns = PartnerPingService(
      firestore: fakeFs,
      platformAudioService: PlatformAudioService(),
      platformOverride: 'ios',
      ensureNotificationsInit: () async {},
      getApnsToken: () async => null,
      getFcmToken: () async {
        fcmRequested = true;
        return 'fcm_ios_1';
      },
      onTokenRefreshStream: const Stream.empty(),
    );
    await iosNoApns.registerPushToken(pairId: 'pair_1', uid: 'uid_b');
    expect(fcmRequested, isFalse);

    final iosWithApns = PartnerPingService(
      firestore: fakeFs,
      platformAudioService: PlatformAudioService(),
      platformOverride: 'ios',
      ensureNotificationsInit: () async {},
      getApnsToken: () async => 'apns_hex_token',
      getFcmToken: () async {
        fcmRequested = true;
        return 'fcm_ios_1';
      },
      onTokenRefreshStream: const Stream.empty(),
    );
    await iosWithApns.registerPushToken(pairId: 'pair_1', uid: 'uid_b');
    expect(fcmRequested, isTrue);
    final iosSnap = await fakeFs
        .collection('pairs')
        .doc('pair_1')
        .collection('pushTokens')
        .doc('uid_b')
        .get();
    expect(iosSnap.data()?['token'], 'fcm_ios_1');
    expect(iosSnap.data()?['platform'], 'ios');
  });

  test('No duplicate alerts when Firestore ping arrives in foreground or background', () async {
    final fakeFs = FakeFirebaseFirestore();
    final audio = _CountingAudioService();
    final service = PartnerPingService(
      firestore: fakeFs,
      platformAudioService: audio,
      platformOverride: 'ios',
    );
    addTearDown(service.stopListening);

    var isForeground = true;
    await service.startListening(
      pairId: 'pair_1',
      myUid: 'uid_a',
      partnerUid: 'uid_b',
      isAppForeground: () => isForeground,
      onMyPrefChanged: (_) {},
      onPartnerPrefChanged: (_) {},
    );

    final now = DateTime.now().toUtc();
    const pingId = 'ping_no_dup_1';
    await fakeFs
        .collection('pairs')
        .doc('pair_1')
        .collection('pings')
        .doc('uid_a')
        .set({
      'senderUid': 'uid_b',
      'pingId': pingId,
      'sentAt': Timestamp.fromDate(now),
    });
    await Future<void>.delayed(const Duration(milliseconds: 30));

    // Same pingId arriving via FCM while in foreground must be deduplicated
    expect(
      sharedPingDeduplicator.shouldProcess(pingId: pingId, sentAt: now),
      isFalse,
    );
    expect(audio.toneCount, 1);

    // Background Firestore arrival must NOT play bundled tone locally (push handles it)
    isForeground = false;
    await fakeFs
        .collection('pairs')
        .doc('pair_1')
        .collection('pings')
        .doc('uid_a')
        .set({
      'senderUid': 'uid_b',
      'pingId': 'ping_bg_1',
      'sentAt': Timestamp.fromDate(now),
    });
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(audio.toneCount, 1);
  });

  testWidgets('Denied notification permission shows warning and Open Settings button', (tester) async {
    final controller = _DeniedNotificationPingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<AppController>.value(
        value: controller,
        child: MaterialApp(
          theme: AppTheme.theme,
          home: const VoiceWorkspaceScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();

    await tester.tap(
      find.byWidgetPredicate((w) => w.runtimeType.toString() == 'TactileSwitch').first,
    );
    await tester.pump();

    expect(find.textContaining('Notifications are turned off'), findsOneWidget);
    expect(find.text('Open Settings'), findsOneWidget);

    await tester.tap(find.text('Open Settings'));
    await tester.pump();
    expect(controller.openedSettings, isTrue);
  });

  test('sendTone surfaces invalidToken feedback from Worker POST /ping', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((req) async {
        await req.drain<void>();
        req.response.statusCode = 200;
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({
          'sent': false,
          'invalidToken': true,
          'platform': 'android',
          'reason': 'Target android push token is invalid or unregistered (404).',
        }));
        await req.response.close();
      });

      final fakeFs = FakeFirebaseFirestore();
      final service = PartnerPingService(
        firestore: fakeFs,
        platformAudioService: PlatformAudioService(),
        getFirebaseIdToken: () async => 'fake-id-token',
        workerBaseUrl: 'http://127.0.0.1:${server.port}',
      );

      final feedbackCompleter = Completer<String>();
      final result = await service.sendTone(
        pairId: 'pair_1',
        senderUid: 'uid_a',
        targetUid: 'uid_b',
        onStatusFeedback: (msg) {
          if (!feedbackCompleter.isCompleted) {
            feedbackCompleter.complete(msg);
          }
        },
      );
      expect(result, 'Sent');
      final feedback = await feedbackCompleter.future.timeout(
        const Duration(seconds: 2),
      );
      expect(feedback, contains('notifications need refresh'));
    }, _PingTestHttpOverrides());
  });

  test('PartnerPingService saves, loads, and tests Bark relay config and skips APNs spam when null', () async {
    final fakeFs = FakeFirebaseFirestore();
    var apnsChecks = 0;
    final service = PartnerPingService(
      firestore: fakeFs,
      platformAudioService: PlatformAudioService(),
      platformOverride: 'ios',
      ensureNotificationsInit: () async {},
      getApnsToken: () async {
        apnsChecks++;
        return null;
      },
      getFcmToken: () async => 'should_not_be_called',
    );

    // Repeated registerPushToken calls should not spam APNs checks once null
    await service.registerPushToken(pairId: 'pair_1', uid: 'uid_b');
    await service.registerPushToken(pairId: 'pair_1', uid: 'uid_b');
    expect(apnsChecks, 1);

    await service.saveBarkConfig(
      pairId: 'pair_1',
      uid: 'uid_b',
      barkKey: 'BarkKey_123456',
      sound: 'bell',
      timeSensitive: true,
    );
    final loaded = await service.loadMyBarkConfig(pairId: 'pair_1', uid: 'uid_b');
    expect(loaded.barkKey, 'BarkKey_123456');
    expect(loaded.sound, 'bell');
    expect(loaded.timeSensitive, isTrue);

    expect(
      () => service.saveBarkConfig(
        pairId: 'pair_1',
        uid: 'uid_b',
        barkKey: 'bad/key?x=1',
      ),
      throwsArgumentError,
    );

    final parsedStatus = PartnerPingService.parseWebPushStatusResponse(
      '{"webPush":{"enabled":true,"updatedAt":"2026-12-29T10:00:00.000Z"}}',
    );
    expect(parsedStatus.enabled, isTrue);
    expect(parsedStatus.updatedAt, isNotNull);

    final parsedCode = PartnerPingService.parseWebPushPairCodeResponse(
      '{"code":"ABCD2345","expiresAt":"2026-12-29T10:10:00.000Z","setupUrl":"https://worker.test/push/?code=ABCD2345"}',
    );
    expect(parsedCode.code, 'ABCD2345');
    expect(parsedCode.setupUrl, contains('/push/?code=ABCD2345'));

    await HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      String? receivedPath;
      Map<String, dynamic>? receivedJson;
      server.listen((req) async {
        receivedPath = req.uri.path;
        final body = await utf8.decoder.bind(req).join();
        receivedJson = jsonDecode(body) as Map<String, dynamic>;
        req.response.statusCode = 200;
        req.response.write('{"code":200}');
        await req.response.close();
      });

      final res = await service.sendTestBarkAlert(
        barkKey: 'BarkKey_123456',
        sound: 'bell',
        barkBaseUrl: 'http://127.0.0.1:${server.port}',
      );
      expect(res, 'Test alert sent');
      expect(receivedPath, '/BarkKey_123456');
      expect(receivedJson?['sound'], 'bell');
    }, _PingTestHttpOverrides());
  });
}

class _PingTestHttpOverrides extends HttpOverrides {}

class _CountingAudioService extends PlatformAudioService {
  int toneCount = 0;

  @override
  Future<void> playBundledTone() async {
    toneCount++;
  }
}

class _DeniedNotificationPingController extends _FakePingController {
  bool denied = false;
  bool openedSettings = false;

  @override
  bool get notificationPermissionDeniedForTones => denied;

  @override
  Future<void> setAllowPartnerTones(bool enabled) async {
    _allow = enabled;
    denied = enabled;
    notifyListeners();
  }

  @override
  Future<void> openAppSettings() async {
    openedSettings = true;
  }
}
