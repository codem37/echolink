import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/config/webrtc_config.dart';
import '../features/location/local_location_database.dart';
import '../features/location/location_model.dart';
import '../features/location/location_permissions.dart';
import '../features/location/location_repository.dart';
import '../features/location/location_service.dart';
import '../features/location/location_sync_service.dart';
import '../models/app_user.dart';
import '../models/pairing_models.dart';
import '../models/session_models.dart';
import '../models/turn_quota_status.dart';
import '../services/audio/platform_audio_service.dart';
import '../services/authentication/auth_service.dart';
import '../services/pairing/pairing_service.dart';
import '../services/webrtc/turn_credential_service.dart';
import '../services/webrtc/webrtc_audio_service.dart';

/// Central application state coordinator for auth, pairing, WebRTC, and audio.
class AppController extends ChangeNotifier {
  AppController({
    required AuthService authService,
    required PairingService pairingService,
    required WebRtcAudioService webRtcService,
    required PlatformAudioService platformAudioService,
    required bool firebaseConfigured,
    LocationSyncService? locationSyncService,
  })  : _authService = authService,
        _pairingService = pairingService,
        _webRtcService = webRtcService,
        _platformAudioService = platformAudioService,
        _firebaseConfigured = firebaseConfigured,
        _locationSyncService = locationSyncService ??
            LocationSyncService(
              localDb: LocalLocationDatabase(),
              repository: LocationRepository(),
              locationService: LocationService(),
            ) {
    _init();
  }

  final AuthService _authService;
  final PairingService _pairingService;
  final WebRtcAudioService _webRtcService;
  final PlatformAudioService _platformAudioService;
  final bool _firebaseConfigured;
  final LocationSyncService _locationSyncService;

  StreamSubscription<AppUser?>? _authSub;
  StreamSubscription<PairConnection?>? _pairSub;
  StreamSubscription<LiveAudioSession?>? _sessionSub;
  StreamSubscription<ConnectionDiagnostics>? _diagSub;
  Timer? _quotaTimer;

  AppUser? _user;
  PairConnection? _activePair;
  PairInvite? _pendingInvite;
  LiveAudioSession? _activeSession;
  TurnQuotaStatus? _turnQuotaStatus;
  ConnectionDiagnostics _diagnostics = const ConnectionDiagnostics.initial();
  EchoPermissionStatus _permissions = const EchoPermissionStatus(
    microphoneGranted: false,
    notificationsGranted: false,
    bluetoothGranted: false,
  );

  bool _isBusy = false;
  bool _isSharing = false;
  bool _isListening = false;
  bool _isLocalMuted = false;
  bool _forceRelayMode = WebRtcConfig.defaultForceRelay;
  bool _speakerphoneOn = true;
  String? _errorMessage;
  String? _infoMessage;

  AppUser? get user => _user;
  PairConnection? get activePair => _activePair;
  PairInvite? get pendingInvite => _pendingInvite;
  LiveAudioSession? get activeSession => _activeSession;
  TurnQuotaStatus? get turnQuotaStatus => _turnQuotaStatus;
  ConnectionDiagnostics get diagnostics => _diagnostics;
  EchoPermissionStatus get permissions => _permissions;

  bool get firebaseConfigured => _firebaseConfigured;
  bool get isBusy => _isBusy;
  bool get isSharing => _isSharing;
  bool get isListening => _isListening;
  bool get isLocalMuted => _isLocalMuted;
  bool get forceRelayMode => _forceRelayMode;
  bool get speakerphoneOn => _speakerphoneOn;
  bool get isTurnEndpointConfigured => _webRtcService.isTurnEndpointConfigured;
  TurnFetchDiagnostics get turnFetchDiagnostics =>
      _webRtcService.lastTurnDiagnostics;
  bool get isLocationSharing => _locationSyncService.isTracking;
  int get pendingLocationCount => _locationSyncService.pendingCount;
  LocationRecord? get lastLocationRecord => _locationSyncService.lastRecord;
  DateTime? get lastLocationUploadedAt => _locationSyncService.lastUploadedAt;
  D1QuotaStatus? get d1QuotaStatus => _locationSyncService.d1Quota;
  String? get locationError => _locationSyncService.lastError;
  LocationPermissionResult? _locationPermissionStatus;
  LocationPermissionResult? get locationPermissionStatus =>
      _locationPermissionStatus;
  String? get errorMessage => _errorMessage;
  String? get infoMessage => _infoMessage;

  bool get isPaired => _activePair != null && _activePair!.isActive;

  PairRole? get currentRole {
    final u = _user;
    final p = _activePair;
    if (u == null || p == null) return null;
    return p.roleForUid(u.uid);
  }

  void _init() {
    _user = _authService.currentUser;
    _platformAudioService.initializeHandlers();
    _platformAudioService.onNotificationStopRequested = () {
      if (_isSharing) {
        stopSharing();
      }
    };
    _platformAudioService.onAudioRouteChanged = (btActive) {
      _diagnostics = _diagnostics.copyWith(bluetoothRouteActive: btActive);
      notifyListeners();
    };
    _platformAudioService.onAudioInterrupted = (event) async {
      if (!(_isSharing || _isListening)) return;
      if (event.isBegan) {
        _webRtcService.handleInterruptionBegan(isTransmitter: _isSharing);
        _infoMessage = 'Audio interrupted (${event.reason}).';
        notifyListeners();
        return;
      }

      var reactivated = event.reactivated;
      if (event.shouldResume && !reactivated) {
        reactivated = await _platformAudioService.reactivateAudioSession(
          isTransmitter: _isSharing,
        );
      }
      await _webRtcService.handleInterruptionEnded(
        shouldResume: event.shouldResume,
        sessionReactivated: reactivated,
        isTransmitter: _isSharing,
      );
      if (event.shouldResume && reactivated) {
        _infoMessage = 'Audio session resumed.';
      }
      notifyListeners();
    };
    _platformAudioService.onAppLifecycleChanged = (state) async {
      if (state == 'foreground' &&
          (_isSharing || _isListening) &&
          _diagnostics.audioInterrupted) {
        final reactivated = await _platformAudioService.reactivateAudioSession(
          isTransmitter: _isSharing,
        );
        await _webRtcService.handleInterruptionEnded(
          shouldResume: reactivated,
          sessionReactivated: reactivated,
          isTransmitter: _isSharing,
        );
        notifyListeners();
      }
    };

    _diagSub = _webRtcService.diagnosticsStream.listen((diag) {
      _diagnostics = diag.copyWith(
        bluetoothRouteActive: _diagnostics.bluetoothRouteActive,
        backgroundServiceActive: _diagnostics.backgroundServiceActive,
      );
      notifyListeners();
    });

    _authSub = _authService.authStateChanges.listen((nextUser) {
      _user = nextUser;
      _pairSub?.cancel();
      _sessionSub?.cancel();
      _activePair = null;
      _activeSession = null;
      _pendingInvite = null;

      if (nextUser != null) {
        refreshTurnStatus();
        _quotaTimer?.cancel();
        _quotaTimer = Timer.periodic(
          const Duration(seconds: 60),
          (_) => refreshTurnStatus(),
        );
        _pairSub = _pairingService.watchActivePair(nextUser.uid).listen((pair) {
          _activePair = pair;
          _sessionSub?.cancel();
          _activeSession = null;
          if (pair != null && pair.isActive) {
            if (pair.transmitterUid == nextUser.uid) {
              unawaited(
                _locationSyncService.syncNativeState(
                  pairId: pair.pairId,
                  getIdToken: _authService.getIdToken,
                  onChanged: notifyListeners,
                ),
              );
            }
            _sessionSub =
                _webRtcService.watchPairSession(pair.pairId).listen((session) {
              _activeSession = session;
              if (session == null || !session.isActive) {
                if (_isListening) {
                  _isListening = false;
                  _platformAudioService.stopAudioSession();
                  if (session?.stopReason == 'turn_quota_exhausted') {
                    _errorMessage =
                        'Monthly relay allowance reached. EchoLink has automatically stopped TURN usage to protect your free allowance. Direct connections may still work. Relay service will reset next month.';
                  }
                }
              }
              notifyListeners();
            });
          } else {
            _stopAllMediaOnUnpair();
          }
          notifyListeners();
        });
      } else {
        _quotaTimer?.cancel();
        _quotaTimer = null;
        _turnQuotaStatus = null;
      }
      notifyListeners();
    });

    refreshPermissions();
  }

  void clearMessages() {
    _errorMessage = null;
    _infoMessage = null;
    notifyListeners();
  }

  Future<void> refreshPermissions() async {
    _permissions = await _platformAudioService.checkPermissions();
    notifyListeners();
  }

  Future<bool> requestMicrophonePermission() async {
    final granted = await _platformAudioService.requestMicrophonePermission();
    await refreshPermissions();
    return granted;
  }

  Future<bool> requestNotificationPermission() async {
    final granted =
        await _platformAudioService.requestNotificationPermission();
    await refreshPermissions();
    return granted;
  }

  Future<bool> requestBluetoothPermission() async {
    final granted = await _platformAudioService.requestBluetoothPermission();
    await refreshPermissions();
    return granted;
  }

  Future<void> openAppSettings() =>
      _platformAudioService.openSystemSettings();

  Future<bool> signIn({
    required String email,
    required String password,
  }) async {
    return _runGuarded(() async {
      await _authService.signInWithEmail(email: email, password: password);
    });
  }

  Future<bool> register({
    required String email,
    required String password,
    required String displayName,
  }) async {
    return _runGuarded(() async {
      await _authService.registerWithEmail(
        email: email,
        password: password,
        displayName: displayName,
      );
    });
  }

  Future<bool> sendPasswordReset(String email) async {
    return _runGuarded(() async {
      await _authService.sendPasswordResetEmail(email);
      _infoMessage =
          'Password reset email sent to ${email.trim()}. Check your inbox.';
    });
  }

  Future<void> signOut() async {
    await stopLocationSharing();
    await stopSharing();
    await stopListening();
    await _authService.signOut();
  }

  Future<PairInvite?> createPairingInvite({required PairRole myRole}) async {
    PairInvite? created;
    await _runGuarded(() async {
      final u = _user;
      if (u == null) throw StateError('Sign in required.');
      created = await _pairingService.createInvite(
        creator: u,
        creatorRole: myRole,
      );
      _pendingInvite = created;
    });
    return created;
  }

  Future<PairInvite?> lookupInvite(String code) async {
    PairInvite? found;
    await _runGuarded(() async {
      found = await _pairingService.fetchInvite(code);
      if (found == null) {
        throw StateError('No invitation found for code "$code".');
      }
      if (found!.used) {
        throw StateError('This invitation has already been used.');
      }
      if (found!.isExpired) {
        throw StateError('This invitation has expired.');
      }
    });
    return found;
  }

  Future<bool> acceptInvite(String code) async {
    return _runGuarded(() async {
      final u = _user;
      if (u == null) throw StateError('Sign in required.');
      final pair = await _pairingService.acceptInvite(
        inviteCode: code,
        accepter: u,
      );
      _activePair = pair;
      _pendingInvite = null;
      _infoMessage = 'Paired with ${pair.partnerNameForUid(u.uid)}.';
    });
  }

  /// Local Preview helper so users without Firebase can inspect both dashboards.
  void togglePreviewPairing({required PairRole asRole}) {
    if (_firebaseConfigured) return;
    final u = _user;
    if (u == null) return;
    if (_pairingService is LocalPreviewPairingService) {
      if (isPaired) {
        _pairingService.setPreviewPair(null);
      } else {
        final isA = asRole == PairRole.transmitter;
        _pairingService.setPreviewPair(
          PairConnection(
            pairId: 'preview-pair',
            memberUids: [u.uid, 'preview-partner'],
            transmitterUid: isA ? u.uid : 'preview-partner',
            listenerUid: isA ? 'preview-partner' : u.uid,
            transmitterName: isA ? u.displayName : 'Partner (Person A)',
            listenerName: isA ? 'Partner (Person B)' : u.displayName,
            status: 'active',
            createdAt: DateTime.now(),
          ),
        );
      }
    }
  }

  Future<bool> unpair() async {
    return _runGuarded(() async {
      final pair = _activePair;
      if (pair == null) return;
      await stopLocationSharing();
      await stopSharing();
      await stopListening();
      await _pairingService.unpair(pair.pairId);
      _activePair = null;
      _activeSession = null;
      _infoMessage = 'Connection unpaired. Access revoked immediately.';
    });
  }

  /// Person A: Starts adaptive background-capable GPS tracking & D1 sync.
  Future<bool> startLocationSharing() async {
    return _runGuarded(() async {
      final u = _user;
      final pair = _activePair;
      if (u == null || pair == null || !pair.isActive) {
        throw StateError('Sign in and pair before sharing location.');
      }
      if (pair.transmitterUid != u.uid) {
        throw StateError('Only Person A (Transmitter) can share location.');
      }

      final perms = await LocationPermissions.requestProgressivePermissions();
      _locationPermissionStatus = perms;
      if (!perms.serviceEnabled) {
        throw StateError('Enable device Location Services (GPS) first.');
      }
      if (!perms.foregroundGranted) {
        throw StateError('Location permission is required for GPS tracking.');
      }

      await _locationSyncService.startTracking(
        pairId: pair.pairId,
        transmitterUserId: u.uid,
        getIdToken: _authService.getIdToken,
        onChanged: notifyListeners,
      );
      _infoMessage = perms.backgroundGranted
          ? 'Location sharing active (adaptive 5–10s updates).'
          : 'Location sharing active. Grant "Allow all the time" / "Always" location permission for locked-screen & background updates.';
    });
  }

  Future<void> openLocationAppSettings() async {
    await LocationPermissions.openLocationAppSettings();
  }

  Future<void> openBatteryOptimizationSettings() async {
    await LocationPermissions.openBatteryOptimizationSettings();
  }

  Future<void> stopLocationSharing() async {
    await _locationSyncService.stopTracking();
    notifyListeners();
  }

  Future<bool> deleteLocationHistory() async {
    return _runGuarded(() async {
      final pair = _activePair;
      if (pair == null) return;
      await stopLocationSharing();
      await _locationSyncService.deleteAllPairLocationData(
        pairId: pair.pairId,
        getIdToken: _authService.getIdToken,
      );
      _infoMessage = 'Location history and current location deleted.';
    });
  }

  /// Person A: Explicitly starts microphone capture and WebRTC streaming.
  Future<bool> startSharing() async {
    if (!_firebaseConfigured) {
      _errorMessage =
          'Live WebRTC audio requires Firebase configuration. Follow SETUP_GUIDE.md to connect your Firebase project.';
      notifyListeners();
      return false;
    }

    return _runGuarded(() async {
      final u = _user;
      final pair = _activePair;
      if (u == null || pair == null || !pair.isActive) {
        throw StateError('You must be signed in and paired before sharing.');
      }
      if (pair.transmitterUid != u.uid) {
        throw StateError('Only Person A can transmit microphone audio.');
      }

      final micOk = await _platformAudioService.requestMicrophonePermission();
      await refreshPermissions();
      if (!micOk) {
        throw StateError(
          'Microphone permission is required to share live audio.',
        );
      }
      await _platformAudioService.requestNotificationPermission();

      final bgOk =
          await _platformAudioService.startTransmitterBackgroundSession(
        partnerName: pair.partnerNameForUid(u.uid),
      );
      _diagnostics = _diagnostics.copyWith(backgroundServiceActive: bgOk);

      await _webRtcService.startTransmitterSession(
        pair: pair,
        transmitterUid: u.uid,
        forceRelay: _forceRelayMode,
      );
      _isSharing = true;
      _infoMessage = 'Microphone active. Waiting for Person B to connect.';
    });
  }

  Future<void> refreshTurnStatus() async {
    if (!_firebaseConfigured || !_webRtcService.isTurnEndpointConfigured) {
      return;
    }
    final status = await _webRtcService.fetchTurnStatus();
    if (status == null) return;
    _turnQuotaStatus = status;

    if (status.turnAvailable) {
      await _webRtcService.warmTurnCredentials();
    } else if ((_isSharing || _isListening) &&
        (_diagnostics.usingTurnRelay || _forceRelayMode)) {
      if (_isSharing) {
        await stopSharing(stopReason: 'turn_quota_exhausted');
      }
      if (_isListening) {
        await stopListening();
      }
      _errorMessage = status.reason ??
          'Monthly relay allowance reached. EchoLink has automatically stopped TURN usage to protect your free allowance. Direct connections may still work. Relay service will reset next month.';
    }
    notifyListeners();
  }

  /// Person A: Immediately stops microphone capture and closes WebRTC.
  Future<void> stopSharing({String? stopReason}) async {
    final sessionId = _activeSession?.sessionId;
    _isSharing = false;
    await _webRtcService.stopTransmitterSession(
      sessionId,
      stopReason: stopReason,
    );
    await _platformAudioService.stopAudioSession();
    _diagnostics = _diagnostics.copyWith(backgroundServiceActive: false);
    notifyListeners();
  }

  /// Person B: Connects to Person A's active stream. Never activates Person A's mic.
  Future<bool> startListening() async {
    if (!_firebaseConfigured) {
      _errorMessage =
          'Live WebRTC playback requires Firebase configuration. Follow SETUP_GUIDE.md to connect your Firebase project.';
      notifyListeners();
      return false;
    }

    return _runGuarded(() async {
      final u = _user;
      final session = _activeSession;
      if (u == null || session == null || !session.isActive) {
        throw StateError(
          'Person A is not currently sharing an active audio session.',
        );
      }

      await _platformAudioService.startListenerAudioSession();
      await _webRtcService.joinAsListener(
        session: session,
        listenerUid: u.uid,
        forceRelay: _forceRelayMode,
      );
      _isListening = true;
      _isLocalMuted = false;
      _infoMessage = 'Connecting to live audio stream...';
    });
  }

  /// Person B: Disconnects from live stream.
  Future<void> stopListening() async {
    final sessionId = _activeSession?.sessionId;
    _isListening = false;
    _isLocalMuted = false;
    await _webRtcService.disconnectListener(sessionId);
    await _platformAudioService.stopAudioSession();
    notifyListeners();
  }

  void toggleLocalMute() {
    _isLocalMuted = !_isLocalMuted;
    _webRtcService.setLocalPlaybackMuted(_isLocalMuted);
    notifyListeners();
  }

  Future<void> toggleSpeakerphone() async {
    _speakerphoneOn = !_speakerphoneOn;
    await _webRtcService.setSpeakerphoneOn(_speakerphoneOn);
    notifyListeners();
  }

  void setForceRelayMode(bool enabled) {
    _forceRelayMode = enabled;
    _diagnostics = _diagnostics.copyWith(relayOnlyMode: enabled);
    notifyListeners();
  }

  Future<void> _stopAllMediaOnUnpair() async {
    _isSharing = false;
    _isListening = false;
    _isLocalMuted = false;
    await _webRtcService.disposeSession();
    await _platformAudioService.stopAudioSession();
  }

  Future<bool> _runGuarded(Future<void> Function() action) async {
    _isBusy = true;
    _errorMessage = null;
    notifyListeners();
    try {
      await action();
      return true;
    } catch (e) {
      _errorMessage = e.toString().replaceFirst('Bad state: ', '');
      return false;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _quotaTimer?.cancel();
    _authSub?.cancel();
    _pairSub?.cancel();
    _sessionSub?.cancel();
    _diagSub?.cancel();
    _webRtcService.disposeSession();
    super.dispose();
  }
}
