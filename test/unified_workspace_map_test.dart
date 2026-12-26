import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:echolink/app/app_controller.dart';
import 'package:echolink/features/location/local_location_database.dart';
import 'package:echolink/features/location/location_model.dart';
import 'package:echolink/features/location/location_repository.dart';
import 'package:echolink/features/location/location_service.dart';
import 'package:echolink/features/location/location_sync_service.dart';
import 'package:echolink/features/workspace/voice_workspace_screen.dart';
import 'package:echolink/models/app_user.dart';
import 'package:echolink/models/microphone_consent.dart';
import 'package:echolink/models/pairing_models.dart';
import 'package:echolink/services/audio/microphone_consent_service.dart';
import 'package:echolink/services/audio/platform_audio_service.dart';
import 'package:echolink/services/authentication/auth_service.dart';
import 'package:echolink/services/pairing/pairing_service.dart';
import 'package:echolink/services/webrtc/webrtc_audio_service.dart';

class _TestLocationSyncService extends LocationSyncService {
  _TestLocationSyncService()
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

class _TestWorkspaceController extends AppController {
  _TestWorkspaceController({
    this.mockCurrent,
    this.mockHistory = const [],
    this.mockMapError,
  }) : super(
          authService: LocalPreviewAuthService(),
          pairingService: LocalPreviewPairingService(),
          webRtcService: WebRtcAudioService(),
          platformAudioService: PlatformAudioService(),
          microphoneConsentService: LocalMicrophoneConsentService(),
          locationSyncService: _TestLocationSyncService(),
          firebaseConfigured: false,
        );

  final LocationRecord? mockCurrent;
  final List<LocationRecord> mockHistory;
  final String? mockMapError;
  int refreshMapCalls = 0;

  final AppUser _user = const AppUser(
    uid: 'uid_a',
    email: 'a@example.com',
    displayName: 'User A',
  );

  final PairConnection _pair = PairConnection(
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
  AppUser? get user => _user;

  @override
  PairConnection? get activePair => _pair;

  @override
  LocationRecord? get remoteCurrentLocation => mockCurrent;

  @override
  List<LocationRecord> get remoteLocationHistory => mockHistory;

  @override
  String? get mapLocationError => mockMapError;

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
  Future<void> refreshMapLocations({int limit = 100}) async {
    refreshMapCalls++;
    notifyListeners();
  }
}

void main() {
  test('LocationRepository.fetchLocationHistory parses D1 JSON response',
      () async {
    final prevOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      req.response
        ..statusCode = 200
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({
          'pairId': 'pair_1',
          'current': {
            'id': 'loc_2',
            'pair_id': 'pair_1',
            'transmitter_user_id': 'uid_a',
            'latitude': 12.9716,
            'longitude': 77.5946,
            'accuracy': 8.5,
            'recorded_at': '2026-12-26T10:00:05.000Z',
          },
          'history': [
            {
              'id': 'loc_2',
              'pair_id': 'pair_1',
              'transmitter_user_id': 'uid_a',
              'latitude': 12.9716,
              'longitude': 77.5946,
              'accuracy': 8.5,
              'recorded_at': '2026-12-26T10:00:05.000Z',
            },
            {
              'id': 'loc_1',
              'pair_id': 'pair_1',
              'transmitter_user_id': 'uid_a',
              'latitude': 12.9710,
              'longitude': 77.5940,
              'accuracy': 12.0,
              'recorded_at': '2026-12-26T10:00:00.000Z',
            },
          ],
        }));
      await req.response.close();
    });

    final repo = LocationRepository(
      baseUrlOverride: 'http://127.0.0.1:${server.port}',
    );
    final res = await repo.fetchLocationHistory(
      pairId: 'pair_1',
      getIdToken: () async => 'test-token',
    );
    await server.close();
    HttpOverrides.global = prevOverrides;

    expect(res.error, isNull);
    expect(res.current?.id, 'loc_2');
    expect(res.history.length, 2);
    expect(res.history.first.latitude, closeTo(12.9716, 0.0001));
  });

  testWidgets(
      'Unified VoiceWorkspaceScreen switches Speak/Listen/Map and preserves mode',
      (WidgetTester tester) async {
    final sample = LocationRecord(
      id: 'loc_1',
      pairId: 'pair_1',
      transmitterUserId: 'uid_a',
      latitude: 12.9716,
      longitude: 77.5946,
      accuracy: 6.0,
      recordedAt: DateTime.utc(2026, 12, 26, 12, 0, 0),
    );
    final controller = _TestWorkspaceController(
      mockCurrent: sample,
      mockHistory: [sample],
    );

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

    expect(find.text('EchoLink · Speak'), findsOneWidget);
    expect(find.text('Start Sharing'), findsOneWidget);

    // Switch to Listen mode
    await tester.tap(find.text('Listen'));
    await tester.pump();
    expect(find.text('EchoLink · Listen'), findsOneWidget);
    expect(find.text('Open Speak Mode'), findsOneWidget);

    // Open Map View from Listen mode, switch Map <-> List, then return -> stays in Listen mode
    await tester.tap(find.text('Map'));
    await tester.pump();
    expect(find.text('EchoLink · Map View'), findsOneWidget);
    expect(find.text('Live Location Map'), findsOneWidget);

    await tester.tap(find.text('List'));
    await tester.pump();
    expect(find.text('12.97160, 77.59460'), findsOneWidget);

    await tester.tap(find.byTooltip('Back to Voice Controls'));
    await tester.pump();
    expect(find.text('EchoLink · Listen'), findsOneWidget);
    expect(tester.takeException(), isNull);

    controller.dispose();
  });

  testWidgets(
      'VoiceWorkspaceScreen adapts cleanly on tablet and desktop viewports',
      (WidgetTester tester) async {
    final controller = _TestWorkspaceController(
      mockMapError: 'Network unavailable',
    );

    await tester.binding.setSurfaceSize(const Size(1280, 800));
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

    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.text('Live Location Map'), findsOneWidget);
    expect(find.text('Network unavailable'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.binding.setSurfaceSize(null);
    controller.dispose();
  });
}
