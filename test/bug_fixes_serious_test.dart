import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import 'package:echolink/features/workspace/shared_map_view.dart';
import 'package:echolink/features/workspace/speak_mode_panel.dart';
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
  final _sessionCtrl = StreamController<LiveAudioSession?>.broadcast();
  int startTransmitterCalls = 0;
  int joinAsListenerCalls = 0;
  int sessionWatchers = 0;

  @override
  Stream<ConnectionDiagnostics> get diagnosticsStream => _diagCtrl.stream;

  @override
  Stream<LiveAudioSession?> watchPairSession(String pairId) {
    sessionWatchers++;
    return _sessionCtrl.stream;
  }

  void emitSession(LiveAudioSession? s) => _sessionCtrl.add(s);

  @override
  Future<String> startTransmitterSession({
    required PairConnection pair,
    required String transmitterUid,
    bool forceRelay = false,
    bool includeVideo = false,
    String? callId,
  }) async {
    startTransmitterCalls++;
    return pair.pairId;
  }

  @override
  Future<void> joinAsListener({
    required LiveAudioSession session,
    required String listenerUid,
    bool forceRelay = false,
    bool sendLocalAudio = false,
    bool includeVideo = false,
  }) async {
    joinAsListenerCalls++;
  }

  @override
  Future<void> stopTransmitterSession(
    String? sessionId, {
    String? stopReason,
  }) async {}

  @override
  Future<void> disconnectListener(String? sessionId) async {}

  @override
  Future<void> disposeSession() async {}

  Future<void> dispose() async {
    await _diagCtrl.close();
    await _sessionCtrl.close();
  }
}

class _FakePlatformAudio extends PlatformAudioService {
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
  Future<void> stopAudioSession() async {}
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

  bool sharing = false;
  int stopCalls = 0;
  final List<String> clearedPairIds = [];

  @override
  bool get isTracking => sharing;

  @override
  Future<void> syncNativeState({
    required String pairId,
    required Future<String?> Function() getIdToken,
    void Function()? onChanged,
  }) async {}

  @override
  Future<void> stopTracking() async {
    sharing = false;
    stopCalls++;
  }

  @override
  Future<void> clearLocalCache(String pairId) async {
    clearedPairIds.add(pairId);
  }

  @override
  Future<bool> deleteAllPairLocationData({
    required String pairId,
    required Future<String?> Function() getIdToken,
  }) async =>
      true;
}

class _FakePartnerPingService extends PartnerPingService {
  _FakePartnerPingService({required super.firestore});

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
  }) async {}
}

Future<void> _pump() => Future<void>.delayed(const Duration(milliseconds: 25));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const userA = AppUser(
    uid: 'uid-a',
    email: 'a@example.com',
    displayName: 'Alice',
  );
  const userB = AppUser(
    uid: 'uid-b',
    email: 'b@example.com',
    displayName: 'Bob',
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

  test('Bug 7: _waitForOfferAndJoinCall ignores stale sessions and cancels on call end',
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

    // Listener starts a voice call
    auth.emitUser(userB);
    await _pump();
    pairing.emitPair(pair);
    await _pump();

    await ctrl.startVoiceCall();
    await _pump();

    // Emit a session from a different/prior call (or no callId) even with a newer timestamp
    webrtc.emitSession(
      LiveAudioSession(
        sessionId: 'pair-1',
        pairId: 'pair-1',
        transmitterUid: 'uid-a',
        listenerUid: 'uid-b',
        status: SessionStatus.sharing,
        callId: 'other-call-id',
        createdAt: DateTime.now().add(const Duration(minutes: 2)),
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
      ),
    );
    await _pump();

    expect(webrtc.joinAsListenerCalls, 0);

    await ctrl.endActiveCall();
    await _pump();

    ctrl.dispose();
    await webrtc.dispose();
    await pairing.dispose();
    await auth.dispose();
  });

  testWidgets('Bug 8: Start/Stop Sharing and Listen Live are disabled during active call',
      (tester) async {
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

    await tester.runAsync(() async {
      auth.emitUser(userA);
      await _pump();
      pairing.emitPair(pair);
      await _pump();
      await ctrl.startVoiceCall();
      await _pump();
    });

    await tester.pumpWidget(
      ChangeNotifierProvider<AppController>.value(
        value: ctrl,
        child: MaterialApp(
          theme: AppTheme.theme,
          home: const Scaffold(body: SpeakModePanel()),
        ),
      ),
    );
    await tester.pump();

    final beforeTap = webrtc.startTransmitterCalls;
    await tester.tap(find.text('Start Sharing'));
    await tester.pump();
    expect(webrtc.startTransmitterCalls, beforeTap);

    // Also verify ListenModePanel disables Listen Live while call is active
    await tester.pumpWidget(
      ChangeNotifierProvider<AppController>.value(
        value: ctrl,
        child: MaterialApp(
          theme: AppTheme.theme,
          home: const Scaffold(body: ListenModePanel()),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Listen Live'));
    await tester.pump();
    expect(ctrl.isListening, isFalse);

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await ctrl.endActiveCall();
      await _pump();
      ctrl.dispose();
      await webrtc.dispose();
      await pairing.dispose();
      await auth.dispose();
    });
  });

  test('Bug 9: calling sharer does not publish mic audio before callee accepts',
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
    await ctrl.startVoiceCall();
    await _pump();

    expect(ctrl.callState, EchoCallState.ringing);
    expect(webrtc.startTransmitterCalls, 0);
    expect(ctrl.isSharing, isFalse);

    // Callee accepts -> call transitions to connecting
    await calls.updateCallState(
      pairId: pair.pairId,
      callState: EchoCallState.connecting,
    );
    await _pump();

    expect(webrtc.startTransmitterCalls, 1);
    expect(ctrl.isSharing, isTrue);

    ctrl.dispose();
    await webrtc.dispose();
    await pairing.dispose();
    await auth.dispose();
  });

  testWidgets('Bug 11: SharedMapView does not draw Person A location under partner name',
      (tester) async {
    final fs = FakeFirebaseFirestore();
    final auth = _FakeAuthService();
    final pairing = _FakePairingService(fs);
    final webrtc = _FakeWebRtcService();
    final audio = _FakePlatformAudio();
    final loc = _FakeLocationSyncService();
    final ping = _FakePartnerPingService(firestore: fs);
    final calls = FirestoreCallSignalingService(firestore: fs);

    final ctrl = _MapTestController(
      authService: auth,
      pairingService: pairing,
      webRtcService: webrtc,
      platformAudioService: audio,
      locationSyncService: loc,
      callSignalingService: calls,
      partnerPingService: ping,
      fs: fs,
    );

    await tester.runAsync(() async {
      auth.emitUser(userA);
      await _pump();
      pairing.emitPair(pair);
      await _pump();
    });

    await tester.pumpWidget(
      ChangeNotifierProvider<AppController>.value(
        value: ctrl,
        child: MaterialApp(
          theme: AppTheme.theme,
          home: const Scaffold(body: SingleChildScrollView(child: SharedMapView())),
        ),
      ),
    );
    await tester.pump();

    // Person A is transmitter; remoteCurrentLocation is Person A's own cloud-synced point.
    // It must NOT be labeled as Bob (partnerName)!
    expect(find.text('Bob'), findsNothing);

    await tester.runAsync(() async {
      ctrl.dispose();
      await webrtc.dispose();
      await pairing.dispose();
      await auth.dispose();
    });
  });

  test('Bug 12: listener deleting history stops sharer location sharing and clears local queue',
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

    loc.sharing = true;
    expect(ctrl.isLocationSharing, isTrue);

    // Listener marks location history deleted
    await pairing.markLocationHistoryDeleted(
      pairId: pair.pairId,
      deletedByUid: 'uid-b',
    );
    await _pump();

    expect(loc.stopCalls, greaterThanOrEqualTo(1));
    expect(loc.clearedPairIds, contains('pair-1'));

    ctrl.dispose();
    await webrtc.dispose();
    await pairing.dispose();
    await auth.dispose();
  });

  test('Bug 13 client: acceptInvite fails if creator already has an active pair',
      () async {
    final fs = FakeFirebaseFirestore();
    final service = FirestorePairingService(firestore: fs);

    const userC = AppUser(uid: 'uid-c', email: 'c@e.com', displayName: 'C');
    final inv1 = await service.createInvite(
      creator: userA,
      creatorRole: PairRole.transmitter,
    );
    final inv2 = await service.createInvite(
      creator: userA,
      creatorRole: PairRole.transmitter,
    );

    await service.acceptInvite(inviteCode: inv1.inviteCode, accepter: userB);

    await expectLater(
      () => service.acceptInvite(inviteCode: inv2.inviteCode, accepter: userC),
      throwsA(isA<StateError>()),
    );
  });

  test('Bug 14: simultaneous startCall rejects second call instead of overwriting',
      () async {
    final fs = FakeFirebaseFirestore();
    final calls = FirestoreCallSignalingService(firestore: fs);

    await calls.startCall(
      pairId: 'pair-1',
      callerUid: 'uid-a',
      calleeUid: 'uid-b',
      callType: EchoCallType.voice,
    );

    await expectLater(
      () => calls.startCall(
        pairId: 'pair-1',
        callerUid: 'uid-b',
        calleeUid: 'uid-a',
        callType: EchoCallType.video,
      ),
      throwsA(isA<StateError>()),
    );

    // Stale ringing call from a killed app (> 90s old) must not block new calls
    final oldTs = DateTime.now().subtract(const Duration(minutes: 2));
    await fs
        .collection('pairs')
        .doc('pair-1')
        .collection('calls')
        .doc('current')
        .update(<String, dynamic>{
      'createdAt': oldTs,
      'updatedAt': oldTs,
    });
    final replacement = await calls.startCall(
      pairId: 'pair-1',
      callerUid: 'uid-b',
      calleeUid: 'uid-a',
      callType: EchoCallType.video,
    );
    expect(replacement.callType, EchoCallType.video);
  });

  test('Bug 14: live connected call with screen locked (30 min old updatedAt) is NOT treated as stale', () async {
    final fs = FakeFirebaseFirestore();
    final calls = FirestoreCallSignalingService(firestore: fs);

    await calls.startCall(
      pairId: 'pair-1',
      callerUid: 'uid-a',
      calleeUid: 'uid-b',
      callType: EchoCallType.voice,
    );
    await calls.updateCallState(
      pairId: 'pair-1',
      callState: EchoCallState.connected,
    );

    final thirtyMinAgo = DateTime.now().subtract(const Duration(minutes: 30));
    await fs
        .collection('pairs')
        .doc('pair-1')
        .collection('calls')
        .doc('current')
        .update(<String, dynamic>{
      'updatedAt': thirtyMinAgo,
    });

    await expectLater(
      () => calls.startCall(
        pairId: 'pair-1',
        callerUid: 'uid-b',
        calleeUid: 'uid-a',
        callType: EchoCallType.voice,
      ),
      throwsA(isA<StateError>()),
    );
  });

  test('Bug 12: LocationSyncService stops tracking and clears local queue on HTTP 410', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const connChannel = MethodChannel('dev.fluttercommunity.plus/connectivity');
    const connStreamChannel =
        MethodChannel('dev.fluttercommunity.plus/connectivity_status');
    messenger.setMockMethodCallHandler(connChannel, (call) async => ['wifi']);
    messenger.setMockMethodCallHandler(connStreamChannel, (call) async => null);
    addTearDown(() {
      messenger.setMockMethodCallHandler(connChannel, null);
      messenger.setMockMethodCallHandler(connStreamChannel, null);
    });

    await HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      int? receivedSessionGen;
      server.listen((req) async {
        final body = await utf8.decoder.bind(req).join();
        if (req.uri.path == '/location/control' && req.method == 'GET') {
          req.response.statusCode = 200;
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({'pairId': 'pair-1', 'deletedGeneration': 2}));
          await req.response.close();
          return;
        }
        if (req.uri.path == '/location/batch' && req.method == 'POST') {
          final decoded = jsonDecode(body) as Map<String, dynamic>;
          receivedSessionGen = (decoded['sessionGeneration'] as num?)?.toInt();
          req.response.statusCode = 410;
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({
            'error': 'Location history was deleted by listener.',
            'code': 'HISTORY_DELETED',
          }));
          await req.response.close();
          return;
        }
        req.response.statusCode = 404;
        await req.response.close();
      });

      final localDb = _TestInMemoryLocationDb();
      final repo = LocationRepository(
        baseUrlOverride: 'http://127.0.0.1:${server.port}',
      );
      final locService = _TestStubLocationService();
      final syncService = LocationSyncService(
        localDb: localDb,
        repository: repo,
        locationService: locService,
      );
      addTearDown(syncService.stopTracking);

      await syncService.startTracking(
        pairId: 'pair-1',
        transmitterUserId: 'uid-a',
        getIdToken: () async => 'fake-token',
      );
      expect(syncService.isTracking, isTrue);

      await syncService.handleCapturedRecord(
        record: LocationRecord(
          id: 'rec-1',
          pairId: 'pair-1',
          transmitterUserId: 'uid-a',
          latitude: 12.9716,
          longitude: 77.5946,
          accuracy: 5.0,
          recordedAt: DateTime.now().toUtc(),
        ),
        getIdToken: () async => 'fake-token',
      );

      expect(receivedSessionGen, 2);
      expect(syncService.isTracking, isFalse);
      expect(await localDb.countPending('pair-1'), 0);
      expect(syncService.lastError, contains('deleted'));
    }, _PassthroughHttpOverrides());
  });
}

class _PassthroughHttpOverrides extends HttpOverrides {}

class _TestInMemoryLocationDb extends LocalLocationDatabase {
  final Map<String, LocationRecord> _rows = {};

  @override
  Future<bool> insertIfNew(LocationRecord record) async {
    if (!record.isValid || _rows.containsKey(record.id)) return false;
    _rows[record.id] = record;
    return true;
  }

  @override
  Future<List<LocationRecord>> getPendingBatch({
    required String pairId,
    int limit = 50,
  }) async {
    return _rows.values
        .where((r) => r.pairId == pairId && r.syncStatus == LocationSyncStatus.pending)
        .take(limit)
        .toList(growable: false);
  }

  @override
  Future<void> markSynced(List<String> ids) async {
    for (final id in ids) {
      final r = _rows[id];
      if (r != null) {
        _rows[id] = r.copyWith(syncStatus: LocationSyncStatus.synced);
      }
    }
  }

  @override
  Future<int> countPending(String pairId) async {
    return _rows.values
        .where((r) => r.pairId == pairId && r.syncStatus == LocationSyncStatus.pending)
        .length;
  }

  @override
  Future<void> deletePairRecords(String pairId) async {
    _rows.removeWhere((_, r) => r.pairId == pairId);
  }
}

class _TestStubLocationService extends LocationService {
  bool _running = false;

  @override
  bool get isRunning => _running;

  @override
  void start({
    required String pairId,
    required String transmitterUserId,
    required void Function(LocationRecord record) onRecord,
    void Function(Object error)? onError,
  }) {
    _running = true;
  }

  @override
  void stop() {
    _running = false;
  }
}

class _MapTestController extends AppController {
  _MapTestController({
    required super.authService,
    required super.pairingService,
    required super.webRtcService,
    required super.platformAudioService,
    required super.locationSyncService,
    required super.callSignalingService,
    required super.partnerPingService,
    required FakeFirebaseFirestore fs,
  }) : super(
          microphoneConsentService: FirestoreMicrophoneConsentService(firestore: fs),
          firebaseConfigured: true,
        );

  @override
  LocationRecord? get remoteCurrentLocation => LocationRecord(
        id: 'loc-1',
        pairId: 'pair-1',
        transmitterUserId: 'uid-a',
        latitude: 12.9716,
        longitude: 77.5946,
        accuracy: 5.0,
        recordedAt: DateTime(2026, 1, 1),
      );
}
