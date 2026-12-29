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
import '../models/microphone_consent.dart';
import '../models/pairing_models.dart';
import '../models/session_models.dart';
import '../models/turn_quota_status.dart';
import '../services/audio/microphone_consent_service.dart';
import '../services/audio/partner_ping_service.dart';
import '../services/audio/platform_audio_service.dart';
import '../services/authentication/auth_service.dart';
import '../services/calls/call_signaling_service.dart';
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
    MicrophoneConsentService? microphoneConsentService,
    CallSignalingService? callSignalingService,
    PartnerPingService? partnerPingService,
    Duration ringTimeout = const Duration(seconds: 45),
  })  : _authService = authService,
        _pairingService = pairingService,
        _webRtcService = webRtcService,
        _platformAudioService = platformAudioService,
        _firebaseConfigured = firebaseConfigured,
        _microphoneConsentService = microphoneConsentService ??
            (firebaseConfigured
                ? FirestoreMicrophoneConsentService()
                : LocalMicrophoneConsentService()),
        _callSignalingService = callSignalingService ??
            (firebaseConfigured
                ? FirestoreCallSignalingService()
                : LocalCallSignalingService()),
        _partnerPingService = partnerPingService ??
            PartnerPingService(
              platformAudioService: platformAudioService,
              getFirebaseIdToken: authService.getIdToken,
            ),
        _locationSyncService = locationSyncService ??
            LocationSyncService(
              localDb: LocalLocationDatabase(),
              repository: LocationRepository(),
              locationService: LocationService(),
            ),
        _ringTimeout = ringTimeout {
    _init();
  }

  final Duration _ringTimeout;

  final AuthService _authService;
  final PairingService _pairingService;
  final WebRtcAudioService _webRtcService;
  final PlatformAudioService _platformAudioService;
  final bool _firebaseConfigured;
  final LocationSyncService _locationSyncService;
  final MicrophoneConsentService _microphoneConsentService;
  final CallSignalingService _callSignalingService;
  final PartnerPingService _partnerPingService;

  StreamSubscription<AppUser?>? _authSub;
  StreamSubscription<PairConnection?>? _pairSub;
  StreamSubscription<LiveAudioSession?>? _sessionSub;
  StreamSubscription<ConnectionDiagnostics>? _diagSub;
  StreamSubscription<UserMicrophoneConsent?>? _myConsentSub;
  StreamSubscription<UserMicrophoneConsent?>? _partnerConsentSub;
  StreamSubscription<List<MicrophoneSessionRequest>>? _micRequestsSub;
  StreamSubscription<CallSessionRecord?>? _callSub;
  StreamSubscription<LiveAudioSession?>? _offerWaitSub;
  StreamSubscription<DateTime?>? _locationControlSub;
  Timer? _quotaTimer;
  Timer? _callDurationTimer;
  Timer? _ringTimeoutTimer;
  Timer? _callFailureGraceTimer;
  bool _callStartedMedia = false;
  bool _disposed = false;
  DateTime? _lastHandledLocationDeletedAt;

  AppUser? _user;
  PairConnection? _activePair;
  PairInvite? _pendingInvite;
  LiveAudioSession? _activeSession;
  UserMicrophoneConsent? _myConsent;
  UserMicrophoneConsent? _partnerConsent;
  List<MicrophoneSessionRequest> _pendingMicRequests = const [];
  LocationRecord? _remoteCurrentLocation;
  List<LocationRecord> _remoteLocationHistory = const [];
  bool _isLoadingMapLocations = false;
  String? _mapLocationError;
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
  bool _isTwoWayMicActive = false;
  bool _isMyMicMuted = false;
  bool _isLocalMuted = false;
  bool _forceRelayMode = WebRtcConfig.defaultForceRelay;
  bool _speakerphoneOn = true;
  AudioOutputRoute _audioOutputRoute = AudioOutputRoute.loudspeaker;
  CallSessionRecord? _activeCall;
  EchoCallState _callState = EchoCallState.idle;
  Duration _callDuration = Duration.zero;
  bool _isCallMinimized = false;
  bool _isCameraEnabled = false;
  bool _isFrontCamera = true;
  String? _errorMessage;
  String? _infoMessage;
  bool _isAppForeground = true;
  bool _allowPartnerTones = false;
  bool _partnerAllowsTones = false;
  String? _pingStatusMessage;
  Timer? _pingStatusTimer;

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
  bool get isTwoWayMicActive => _isTwoWayMicActive;
  bool get isMyMicMuted => _isMyMicMuted;
  bool get isMicCapturing =>
      (_isSharing || _isTwoWayMicActive) &&
      !_isMyMicMuted &&
      !_diagnostics.audioInterrupted &&
      _webRtcService.hasActiveLocalAudioTrack;
  bool get isLocalMuted => _isLocalMuted;
  UserMicrophoneConsent? get myMicrophoneConsent => _myConsent;
  UserMicrophoneConsent? get partnerMicrophoneConsent => _partnerConsent;
  List<MicrophoneSessionRequest> get pendingMicrophoneRequests =>
      _pendingMicRequests;
  bool get forceRelayMode => _forceRelayMode;
  bool get speakerphoneOn => _speakerphoneOn;
  AudioOutputRoute get audioOutputRoute => _audioOutputRoute;
  CallSessionRecord? get activeCall => _activeCall;
  EchoCallState get callState => _callState;
  EchoCallType? get activeCallType => _activeCall?.callType;
  Duration get callDuration => _callDuration;
  bool get isCallMinimized => _isCallMinimized;
  bool get isCameraEnabled => _isCameraEnabled;
  bool get isFrontCamera => _isFrontCamera;
  WebRtcAudioService get webRtcService => _webRtcService;
  bool get isTurnEndpointConfigured => _webRtcService.isTurnEndpointConfigured;
  TurnFetchDiagnostics get turnFetchDiagnostics =>
      _webRtcService.lastTurnDiagnostics;
  bool get isLocationSharing => _locationSyncService.isTracking;
  int get pendingLocationCount => _locationSyncService.pendingCount;
  LocationRecord? get lastLocationRecord => _locationSyncService.lastRecord;
  DateTime? get lastLocationUploadedAt => _locationSyncService.lastUploadedAt;
  LocationRecord? get remoteCurrentLocation => _remoteCurrentLocation;
  List<LocationRecord> get remoteLocationHistory => _remoteLocationHistory;
  bool get isLoadingMapLocations => _isLoadingMapLocations;
  String? get mapLocationError => _mapLocationError;
  D1QuotaStatus? get d1QuotaStatus => _locationSyncService.d1Quota;
  String? get locationError => _locationSyncService.lastError;
  LocationPermissionResult? _locationPermissionStatus;
  LocationPermissionResult? get locationPermissionStatus =>
      _locationPermissionStatus;
  String? get errorMessage => _errorMessage;
  String? get infoMessage => _infoMessage;
  bool get allowPartnerTones => _allowPartnerTones;
  bool get partnerAllowsTones => _partnerAllowsTones;
  String? get pingStatusMessage => _pingStatusMessage;
  bool _notificationPermissionDeniedForTones = false;
  bool get notificationPermissionDeniedForTones =>
      _notificationPermissionDeniedForTones;
  String? _barkKey;
  String? _barkSound;
  bool _barkTimeSensitive = false;
  bool _webPushEnabled = false;
  String? _webPushPairCode;
  String? _webPushSetupUrl;
  DateTime? _webPushCodeExpiresAt;
  String? get barkKey => _barkKey;
  String? get barkSound => _barkSound;
  bool get barkTimeSensitive => _barkTimeSensitive;
  bool get webPushEnabled => _webPushEnabled;
  String? get webPushPairCode => _webPushPairCode;
  String? get webPushSetupUrl => _webPushSetupUrl;
  DateTime? get webPushCodeExpiresAt => _webPushCodeExpiresAt;

  bool get isPaired => _activePair != null && _activePair!.isActive;

  PairRole? get currentRole {
    final u = _user;
    final p = _activePair;
    if (u == null || p == null) return null;
    return p.roleForUid(u.uid);
  }

  void _init() {
    _user = _authService.currentUser;
    if (!kIsWeb) {
      unawaited(ensurePingNotificationsInitialized());
    }
    _platformAudioService.initializeHandlers();
    _platformAudioService.onNotificationStopRequested = () {
      if (_callState.isActive) {
        endActiveCall();
      } else if (_isSharing) {
        stopSharing();
      } else if (_isListening) {
        stopListening();
      }
    };
    _platformAudioService.onNotificationMuteToggled = () {
      if (_callState.isActive || _isSharing || _isTwoWayMicActive) {
        toggleMyMicMute();
      }
    };
    _platformAudioService.onCallKitAnswerRequested = () {
      if (_activeCall != null && _callState == EchoCallState.incoming) {
        unawaited(acceptIncomingCall());
      } else if (_myConsent?.microphoneConsentEnabled == true && !_isSharing) {
        startSharing();
      }
    };
    _platformAudioService.onCallKitMuteChanged = (muted) {
      if (_isSharing || _isTwoWayMicActive) {
        _isMyMicMuted = muted;
        _webRtcService.setManualMicMuted(muted);
        notifyListeners();
      }
    };
    _platformAudioService.onAudioRouteChanged = (btActive) {
      _diagnostics = _diagnostics.copyWith(bluetoothRouteActive: btActive);
      notifyListeners();
    };
    _platformAudioService.onAudioInterrupted = (event) async {
      if (!(_isSharing || _isListening || _callState.isActive)) return;
      if (event.isBegan) {
        _webRtcService.handleInterruptionBegan(isTransmitter: _isSharing);
        if (_callState == EchoCallState.connected) {
          _callState = EchoCallState.held;
        }
        _infoMessage =
            'EchoLink paused while another phone or VoIP call is active.';
        unawaited(_syncMyConsentState(streamActive: false));
        notifyListeners();
        return;
      }

      // While a call is Held after an external call, require explicit user
      // Resume Call action instead of automatically restarting the microphone.
      if (_callState == EchoCallState.held) {
        _infoMessage = event.shouldResume
            ? 'External call ended. Tap Resume Call when ready.'
            : 'EchoLink call remains on hold.';
        notifyListeners();
        return;
      }

      var reactivated = event.reactivated;
      if (event.shouldResume && !reactivated) {
        reactivated = await _platformAudioService.reactivateAudioSession(
          isTransmitter: _isSharing || _isTwoWayMicActive,
        );
      }
      await _webRtcService.handleInterruptionEnded(
        shouldResume: event.shouldResume,
        sessionReactivated: reactivated,
        isTransmitter: _isSharing || _isTwoWayMicActive,
      );
      if (event.shouldResume && reactivated) {
        if (_callState == EchoCallState.held) {
          _callState = EchoCallState.connected;
        }
        _infoMessage = 'Audio session resumed.';
      }
      unawaited(_syncMyConsentState(streamActive: isMicCapturing));
      notifyListeners();
    };
    _platformAudioService.onAppLifecycleChanged = (state) async {
      _isAppForeground = state == 'foreground';
      if (state == 'background') {
        _webRtcService.pauseVideoForBackground();
      } else if (state == 'foreground' && _callState != EchoCallState.held) {
        _webRtcService.resumeVideoFromBackground();
      }
      if (state == 'foreground' &&
          _user != null &&
          _activePair != null &&
          _activePair!.isActive) {
        unawaited(_partnerPingService.registerPushToken(
          pairId: _activePair!.pairId,
          uid: _user!.uid,
        ));
      }
      if (state == 'foreground' &&
          _callState.isActive &&
          _activePair != null) {
        unawaited(
          _callSignalingService.updateCallState(
            pairId: _activePair!.pairId,
            callState: _callState,
          ),
        );
      }
      if (state == 'foreground' &&
          (_isSharing || _isListening) &&
          _callState != EchoCallState.held &&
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
      if (_callState.isActive) {
        final canPromoteToConnected = _callState == EchoCallState.connecting ||
            _callState == EchoCallState.reconnecting ||
            (_callState == EchoCallState.ringing &&
                (_activeCall?.callState == EchoCallState.connecting ||
                    _activeCall?.callState == EchoCallState.connected));
        if (diag.phase == WebRtcConnectionPhase.connected &&
            canPromoteToConnected) {
          _stopCallFailureGraceTimer();
          _stopRingTimeout();
          _callState = EchoCallState.connected;
          _startCallDurationTimer();
          _platformAudioService.reportCallConnected();
          final pair = _activePair;
          if (pair != null &&
              _activeCall?.callState != EchoCallState.connected) {
            unawaited(_callSignalingService.updateCallState(
              pairId: pair.pairId,
              callState: EchoCallState.connected,
              markConnected: true,
            ));
          }
        } else if (diag.phase == WebRtcConnectionPhase.failed) {
          final pairId = _activePair?.pairId;
          if (pairId != null) {
            _callFailureGraceTimer ??= Timer(
              const Duration(seconds: 15),
              () {
                _callFailureGraceTimer = null;
                if (_callState.isActive &&
                    _diagnostics.phase == WebRtcConnectionPhase.failed &&
                    _activePair?.pairId == pairId) {
                  unawaited(_failActiveCall(pairId));
                }
              },
            );
          }
        } else if (diag.phase == WebRtcConnectionPhase.connecting ||
            diag.phase == WebRtcConnectionPhase.reconnecting) {
          _stopCallFailureGraceTimer();
          if (diag.phase == WebRtcConnectionPhase.reconnecting &&
              _callState == EchoCallState.connected) {
            _callState = EchoCallState.reconnecting;
          }
        }
      }
      notifyListeners();
    });

    _authSub = _authService.authStateChanges.listen((nextUser) {
      _user = nextUser;
      _pairSub?.cancel();
      _sessionSub?.cancel();
      _myConsentSub?.cancel();
      _partnerConsentSub?.cancel();
      _micRequestsSub?.cancel();
      _callSub?.cancel();
      _offerWaitSub?.cancel();
      _offerWaitSub = null;
      _locationControlSub?.cancel();
      _locationControlSub = null;
      _lastHandledLocationDeletedAt = null;
      _activePair = null;
      _activeSession = null;
      _activeCall = null;
      _callState = EchoCallState.idle;
      _stopCallDurationTimer();
      _pendingInvite = null;
      _myConsent = null;
      _partnerConsent = null;
      _pendingMicRequests = const [];
      _allowPartnerTones = false;
      _partnerAllowsTones = false;
      _pingStatusMessage = null;
      _notificationPermissionDeniedForTones = false;
      _barkKey = null;
      _barkSound = null;
      _barkTimeSensitive = false;
      _webPushEnabled = false;
      _webPushPairCode = null;
      _webPushSetupUrl = null;
      _webPushCodeExpiresAt = null;
      unawaited(_partnerPingService.stopListening());

      if (nextUser != null) {
        refreshTurnStatus();
        _quotaTimer?.cancel();
        _quotaTimer = Timer.periodic(
          const Duration(seconds: 60),
          (_) => refreshTurnStatus(),
        );
        _pairSub = _pairingService.watchActivePair(nextUser.uid).listen((pair) {
          final previousPair = _activePair;
          _activePair = pair;
          _sessionSub?.cancel();
          _myConsentSub?.cancel();
          _partnerConsentSub?.cancel();
          _micRequestsSub?.cancel();
          _callSub?.cancel();
          _offerWaitSub?.cancel();
          _offerWaitSub = null;
          _locationControlSub?.cancel();
          _locationControlSub = null;
          _lastHandledLocationDeletedAt = null;
          _activeSession = null;
          _activeCall = null;
          _callState = EchoCallState.idle;
          _stopCallDurationTimer();
          _myConsent = null;
          _partnerConsent = null;
          _pendingMicRequests = const [];
          _allowPartnerTones = false;
          _partnerAllowsTones = false;
          _pingStatusMessage = null;
          _notificationPermissionDeniedForTones = false;
          _barkKey = null;
          _barkSound = null;
          _barkTimeSensitive = false;
          _webPushEnabled = false;
          _webPushPairCode = null;
          _webPushSetupUrl = null;
          _webPushCodeExpiresAt = null;
          unawaited(_partnerPingService.stopListening());
          if (pair != null && pair.isActive) {
            final partnerUid = pair.partnerUidForUid(nextUser.uid);
            _callSub = _callSignalingService
                .watchCurrentCall(pair.pairId)
                .listen((call) async {
              _activeCall = call;
              if (call == null) {
                notifyListeners();
                return;
              }
              if (call.calleeUid == nextUser.uid &&
                  call.callState == EchoCallState.ringing &&
                  !_callState.isActive) {
                final age = DateTime.now().difference(call.createdAt);
                if (age > const Duration(seconds: 60)) {
                  // Ignore stale ringing calls from earlier sessions.
                  notifyListeners();
                  return;
                }
                final externalBusy =
                    await _platformAudioService.isExternalCallActive();
                if (externalBusy) {
                  // Do not interrupt or disturb an active SIM/WhatsApp call.
                  await _callSignalingService.updateCallState(
                    pairId: pair.pairId,
                    callState: EchoCallState.busy,
                  );
                  _infoMessage =
                      'Missed EchoLink call while another call was active.';
                } else {
                  _callState = EchoCallState.incoming;
                  _isCallMinimized = false;
                  _isCameraEnabled = call.callType == EchoCallType.video;
                  _startRingTimeout(pair.pairId);
                }
              } else if (call.callState == EchoCallState.connecting) {
                if (_callState == EchoCallState.ringing ||
                    _callState == EchoCallState.outgoing) {
                  _stopRingTimeout();
                  _callState = EchoCallState.connecting;
                  if (pair.transmitterUid == nextUser.uid && !_isSharing) {
                    unawaited(() async {
                      try {
                        await _webRtcService.startTransmitterSession(
                          pair: pair,
                          transmitterUid: nextUser.uid,
                          forceRelay: _forceRelayMode,
                          includeVideo: call.callType == EchoCallType.video,
                          callId: call.callId,
                        );
                        _isSharing = true;
                        notifyListeners();
                      } catch (_) {
                        await _failActiveCall(pair.pairId);
                      }
                    }());
                  }
                }
              } else if (call.callState == EchoCallState.busy ||
                  call.callState == EchoCallState.rejected ||
                  call.callState == EchoCallState.ended ||
                  call.callState == EchoCallState.missed ||
                  call.callState == EchoCallState.failed) {
                if (_callState.isActive) {
                  _stopRingTimeout();
                  await _cleanupLocalCallMedia();
                  _callState = call.callState;
                  _infoMessage = call.callState.label;
                }
              }
              notifyListeners();
            });
            _myConsentSub = _microphoneConsentService
                .watchConsent(pairId: pair.pairId, uid: nextUser.uid)
                .listen((c) {
              _myConsent = c;
              notifyListeners();
            });
            _partnerConsentSub = _microphoneConsentService
                .watchConsent(pairId: pair.pairId, uid: partnerUid)
                .listen((c) {
              final wasEnabled = _partnerConsent?.microphoneConsentEnabled ?? false;
              _partnerConsent = c;
              if (wasEnabled && c != null && !c.microphoneConsentEnabled) {
                _infoMessage =
                    '${pair.partnerNameForUid(nextUser.uid)} revoked microphone consent.';
                if (_isListening && c.uid == pair.transmitterUid) {
                  unawaited(stopListening());
                }
              }
              notifyListeners();
            });
            _micRequestsSub = _microphoneConsentService
                .watchPendingRequests(
                  pairId: pair.pairId,
                  targetUid: nextUser.uid,
                )
                .listen((reqs) {
              _pendingMicRequests = reqs;
              notifyListeners();
            });
            if (pair.transmitterUid == nextUser.uid) {
              unawaited(
                _locationSyncService.syncNativeState(
                  pairId: pair.pairId,
                  getIdToken: _authService.getIdToken,
                  onChanged: notifyListeners,
                ),
              );
              _locationControlSub = _pairingService
                  .watchLocationHistoryDeletedAt(pair.pairId)
                  .listen((deletedAt) async {
                if (deletedAt == null) return;
                final last = _lastHandledLocationDeletedAt;
                if (last != null && !deletedAt.isAfter(last)) return;
                _lastHandledLocationDeletedAt = deletedAt;
                if (isLocationSharing || pendingLocationCount > 0) {
                  await stopLocationSharing();
                  await _locationSyncService.clearLocalCache(pair.pairId);
                  _infoMessage =
                      'Partner deleted location history. Location sharing stopped and local queue cleared.';
                  notifyListeners();
                }
              });
            }
            unawaited(_partnerPingService.startListening(
              pairId: pair.pairId,
              myUid: nextUser.uid,
              partnerUid: partnerUid,
              isAppForeground: () => _isAppForeground,
              onMyPrefChanged: (enabled) {
                _allowPartnerTones = enabled;
                notifyListeners();
              },
              onPartnerPrefChanged: (enabled) {
                _partnerAllowsTones = enabled;
                notifyListeners();
              },
            ));
            unawaited(_loadAndRegisterPushTokens(pair.pairId, nextUser.uid));
            _sessionSub =
                _webRtcService.watchPairSession(pair.pairId).listen((session) {
              _activeSession = session;
              if (session == null || !session.isActive) {
                if (_isListening) {
                  _isListening = false;
                  _isTwoWayMicActive = false;
                  _isMyMicMuted = false;
                  _platformAudioService.stopAudioSession();
                  unawaited(_syncMyConsentState(
                    serviceActive: false,
                    streamActive: false,
                  ));
                  if (session?.stopReason == 'turn_quota_exhausted') {
                    _errorMessage =
                        'Monthly relay allowance reached. EchoLink has automatically stopped TURN usage to protect your free allowance. Direct connections may still work. Relay service will reset next month.';
                  } else if (session?.stopReason == 'consent_revoked') {
                    _infoMessage =
                        'Partner revoked microphone consent. Voice session stopped.';
                  }
                }
              }
              notifyListeners();
            });
          } else {
            _stopAllMediaOnUnpair(previousPair);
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
    if (!_permissions.microphoneGranted) {
      if (_isSharing) {
        await stopSharing(stopReason: 'os_permission_revoked');
      } else if (_isTwoWayMicActive) {
        await disableTwoWayMic();
      } else {
        await _syncMyConsentState(
          serviceActive: false,
          streamActive: false,
        );
      }
    }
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
      _user = await _authService.registerWithEmail(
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
    final u = _user;
    final pair = _activePair;
    if (u != null && pair != null) {
      await _partnerPingService.deletePushToken(
        pairId: pair.pairId,
        uid: u.uid,
      );
    }
    await _partnerPingService.stopListening();
    await stopLocationSharing();
    await _clearCachedLocationData(pair?.pairId);
    await stopSharing();
    await stopListening();
    await _authService.signOut();
  }

  Future<PairInvite?> createPairingInvite({required PairRole myRole}) async {
    PairInvite? created;
    await _runGuarded(() async {
      final latest = _authService.currentUser;
      if (latest != null) _user = latest;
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
      final latest = _authService.currentUser;
      if (latest != null) _user = latest;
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
      final u = _user;
      final pair = _activePair;
      if (pair == null) return;
      if (u != null) {
        await _partnerPingService.deletePushToken(
          pairId: pair.pairId,
          uid: u.uid,
        );
      }
      await _partnerPingService.stopListening();
      await stopLocationSharing();
      await _clearCachedLocationData(pair.pairId);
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
      final u = _user;
      final pair = _activePair;
      if (u == null || pair == null) return;
      if (pair.roleForUid(u.uid) != PairRole.listener) {
        throw StateError(
          'Only Person B (Listener) can delete location history.',
        );
      }
      await stopLocationSharing();
      final deleted = await _locationSyncService.deleteAllPairLocationData(
        pairId: pair.pairId,
        getIdToken: _authService.getIdToken,
      );
      if (!deleted) {
        throw StateError(
          _locationSyncService.lastError ??
              'Could not delete server location history.',
        );
      }
      await _pairingService.markLocationHistoryDeleted(
        pairId: pair.pairId,
        deletedByUid: u.uid,
      );
      _infoMessage = 'Location history and current location deleted.';
      _remoteCurrentLocation = null;
      _remoteLocationHistory = const [];
    });
  }

  /// Refreshes device location permission state without prompting.
  Future<void> refreshLocationPermissions() async {
    _locationPermissionStatus = await LocationPermissions.check();
    notifyListeners();
  }

  /// Requests progressive location permission and updates state.
  Future<void> requestLocationPermission() async {
    _locationPermissionStatus =
        await LocationPermissions.requestProgressivePermissions();
    notifyListeners();
  }

  /// Requests camera permission and refreshes permission state.
  Future<bool> requestCameraPermission() async {
    final ok = await _platformAudioService.requestCameraPermission();
    await refreshPermissions();
    return ok;
  }

  /// Fetches real D1 current + history locations for the shared Map View.
  Future<void> refreshMapLocations({int limit = 100}) async {
    final pair = _activePair;
    if (pair == null || !pair.isActive) return;
    await refreshLocationPermissions();
    if (!_firebaseConfigured) {
      _mapLocationError = null;
      notifyListeners();
      return;
    }
    _isLoadingMapLocations = true;
    _mapLocationError = null;
    notifyListeners();
    try {
      final result = await _locationSyncService.fetchCloudLocationHistory(
        pairId: pair.pairId,
        getIdToken: _authService.getIdToken,
        limit: limit,
      );
      _remoteCurrentLocation = result.current;
      _remoteLocationHistory = result.history;
      _mapLocationError = result.error;
    } finally {
      _isLoadingMapLocations = false;
      notifyListeners();
    }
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

      final bgOk = await _platformAudioService.startVoiceForegroundSession(
        partnerName: pair.partnerNameForUid(u.uid),
        includeMicrophone: true,
        includeMediaPlayback: true,
      );
      final nativeServiceActive =
          await _platformAudioService.getNativeVoiceServiceActive() ?? bgOk;
      _diagnostics =
          _diagnostics.copyWith(backgroundServiceActive: nativeServiceActive);
      if (!kIsWeb &&
          defaultTargetPlatform == TargetPlatform.android &&
          !bgOk) {
        throw StateError(
          'Could not start Android microphone foreground service. Reopen EchoLink and ensure microphone permission is granted.',
        );
      }

      await _webRtcService.startTransmitterSession(
        pair: pair,
        transmitterUid: u.uid,
        forceRelay: _forceRelayMode,
      );
      _isSharing = true;
      _isMyMicMuted = false;
      final capturing = _webRtcService.hasActiveLocalAudioTrack;
      _infoMessage = capturing
          ? 'Microphone active. Waiting for Person B to connect.'
          : 'Voice service active. Waiting for microphone capture.';
      unawaited(_syncMyConsentState(
        serviceActive: nativeServiceActive,
        streamActive: capturing,
        touchLastActive: capturing,
      ));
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
    _isMyMicMuted = false;
    await _webRtcService.stopTransmitterSession(
      sessionId,
      stopReason: stopReason,
    );
    await _platformAudioService.stopAudioSession();
    _diagnostics = _diagnostics.copyWith(backgroundServiceActive: false);
    await _syncMyConsentState(
      serviceActive: false,
      streamActive: false,
    );
    notifyListeners();
  }

  /// Bilateral standing consent: only the microphone owner can enable/revoke.
  /// Revoking immediately stops outgoing microphone capture and service.
  Future<bool> setStandingMicrophoneConsent(bool enabled) async {
    return _runGuarded(() async {
      final u = _user;
      final pair = _activePair;
      if (u == null || pair == null || !pair.isActive) {
        throw StateError('You must be signed in and paired to set consent.');
      }

      var micGranted = _permissions.microphoneGranted;
      if (enabled && !micGranted) {
        micGranted = await _platformAudioService.requestMicrophonePermission();
        await refreshPermissions();
        if (!micGranted) {
          throw StateError(
            'OS microphone permission is required to enable standing consent.',
          );
        }
      }

      if (!enabled) {
        if (_isSharing) {
          await stopSharing(stopReason: 'consent_revoked');
        }
        if (_isTwoWayMicActive) {
          await disableTwoWayMic();
        }
      }

      final base = _myConsent ??
          UserMicrophoneConsent.initial(uid: u.uid, pairId: pair.pairId);
      final updated = base.copyWith(
        microphoneConsentEnabled: enabled,
        microphoneSystemPermissionGranted: micGranted,
        microphoneServiceActive: enabled ? (_isSharing || _isTwoWayMicActive) : false,
        microphoneStreamActive: enabled ? (_isSharing || _isTwoWayMicActive) : false,
        microphoneConsentUpdatedAt: DateTime.now(),
      );
      await _microphoneConsentService.upsertConsent(updated);
      _myConsent = updated;
      _infoMessage = enabled
          ? 'Standing microphone consent enabled. You can revoke it anytime.'
          : 'Standing microphone consent revoked and outgoing mic stopped.';
    });
  }

  /// Partner requests a live voice session when owner's standing consent is enabled.
  Future<bool> requestPartnerVoiceSession() async {
    return _runGuarded(() async {
      final u = _user;
      final pair = _activePair;
      if (u == null || pair == null || !pair.isActive) {
        throw StateError('You must be signed in and paired.');
      }
      final partnerUid = pair.partnerUidForUid(u.uid);
      if (_partnerConsent?.microphoneConsentEnabled != true) {
        throw StateError(
          '${pair.partnerNameForUid(u.uid)} has not enabled standing microphone consent.',
        );
      }
      await _microphoneConsentService.requestSession(
        pairId: pair.pairId,
        requesterUid: u.uid,
        targetUid: partnerUid,
      );
      _infoMessage =
          'Session request sent to ${pair.partnerNameForUid(u.uid)}.';
    });
  }

  Future<void> respondToMicRequest(
    MicrophoneSessionRequest request, {
    required bool accept,
  }) async {
    await _microphoneConsentService.updateRequestStatus(
      pairId: request.pairId,
      requestId: request.requestId,
      status: accept ? 'accepted' : 'rejected',
    );
    if (!accept) return;
    final u = _user;
    final pair = _activePair;
    if (u == null || pair == null) return;
    if (pair.transmitterUid == u.uid) {
      await startSharing();
    } else if (_isListening) {
      await enableTwoWayMic();
    } else if (_activeSession != null && _activeSession!.isActive) {
      await startListening(enableTwoWayMic: true);
    } else {
      _errorMessage =
          'No active session to join. Ask your partner to start sharing first.';
      notifyListeners();
    }
  }

  /// Person B: Enables their own microphone in an active two-way session.
  Future<bool> enableTwoWayMic() async {
    return _runGuarded(() async {
      final u = _user;
      final pair = _activePair;
      if (u == null || pair == null || !_isListening) {
        throw StateError('Join the live session before enabling your mic.');
      }
      final micOk = await _platformAudioService.requestMicrophonePermission();
      await refreshPermissions();
      if (!micOk) {
        throw StateError('Microphone permission is required for two-way audio.');
      }
      final bgOk = await _platformAudioService.startVoiceForegroundSession(
        partnerName: pair.partnerNameForUid(u.uid),
        includeMicrophone: true,
        includeMediaPlayback: true,
      );
      _diagnostics = _diagnostics.copyWith(backgroundServiceActive: bgOk);
      if (!kIsWeb &&
          defaultTargetPlatform == TargetPlatform.android &&
          !bgOk) {
        throw StateError(
          'Could not promote Android microphone foreground service. Reopen EchoLink and ensure microphone permission is granted.',
        );
      }
      await _webRtcService.enableListenerMicrophone(pair.pairId);
      _isTwoWayMicActive = true;
      _isMyMicMuted = false;
      final capturing = _webRtcService.hasActiveLocalAudioTrack;
      await _syncMyConsentState(
        serviceActive: bgOk,
        streamActive: capturing,
        touchLastActive: capturing,
      );
    });
  }

  /// Person B: Stops only Person B's outgoing mic without interrupting Person A.
  Future<void> disableTwoWayMic() async {
    _isTwoWayMicActive = false;
    _isMyMicMuted = false;
    await _webRtcService.disableListenerMicrophone();
    var serviceStillActive = false;
    if (_isListening) {
      final pair = _activePair;
      final u = _user;
      serviceStillActive = await _platformAudioService.startVoiceForegroundSession(
        partnerName: (pair != null && u != null)
            ? pair.partnerNameForUid(u.uid)
            : 'your partner',
        includeMicrophone: false,
        includeMediaPlayback: true,
      );
    }
    _diagnostics =
        _diagnostics.copyWith(backgroundServiceActive: serviceStillActive);
    await _syncMyConsentState(
      serviceActive: serviceStillActive,
      streamActive: false,
    );
    notifyListeners();
  }

  void toggleMyMicMute() {
    _isMyMicMuted = !_isMyMicMuted;
    _webRtcService.setManualMicMuted(_isMyMicMuted);
    unawaited(_platformAudioService.setMicMuted(_isMyMicMuted));
    unawaited(_syncMyConsentState(
      streamActive: isMicCapturing,
      touchLastActive: isMicCapturing,
    ));
    notifyListeners();
  }

  Future<void> _syncMyConsentState({
    bool? serviceActive,
    bool? streamActive,
    bool touchLastActive = false,
  }) async {
    final u = _user;
    final pair = _activePair;
    if (u == null || pair == null || !pair.isActive) return;
    final base = _myConsent ??
        UserMicrophoneConsent.initial(uid: u.uid, pairId: pair.pairId);
    final updated = base.copyWith(
      microphoneSystemPermissionGranted: _permissions.microphoneGranted,
      microphoneServiceActive: serviceActive,
      microphoneStreamActive: streamActive,
      microphoneLastActiveAt:
          touchLastActive ? DateTime.now() : base.microphoneLastActiveAt,
      microphoneConsentUpdatedAt: DateTime.now(),
    );
    _myConsent = updated;
    try {
      await _microphoneConsentService.upsertConsent(updated);
    } catch (_) {}
  }

  /// Person B: Connects to Person A's active stream. Never activates Person A's mic.
  Future<bool> startListening({bool enableTwoWayMic = false}) async {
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

      if (enableTwoWayMic) {
        final micOk = await _platformAudioService.requestMicrophonePermission();
        await refreshPermissions();
        if (!micOk) {
          throw StateError(
            'Microphone permission is required for two-way audio.',
          );
        }
      }
      final partnerName =
          _activePair?.partnerNameForUid(u.uid) ?? 'your partner';
      final bgOk = await _platformAudioService.startVoiceForegroundSession(
        partnerName: partnerName,
        includeMicrophone: enableTwoWayMic,
        includeMediaPlayback: true,
      );
      _diagnostics = _diagnostics.copyWith(backgroundServiceActive: bgOk);
      if (enableTwoWayMic &&
          !kIsWeb &&
          defaultTargetPlatform == TargetPlatform.android &&
          !bgOk) {
        throw StateError(
          'Could not start Android microphone foreground service. Reopen EchoLink and ensure microphone permission is granted.',
        );
      }
      await _webRtcService.joinAsListener(
        session: session,
        listenerUid: u.uid,
        forceRelay: _forceRelayMode,
        sendLocalAudio: enableTwoWayMic,
      );
      _isListening = true;
      _isTwoWayMicActive = enableTwoWayMic;
      _isMyMicMuted = false;
      _isLocalMuted = false;
      final capturing =
          enableTwoWayMic && _webRtcService.hasActiveLocalAudioTrack;
      unawaited(_syncMyConsentState(
        serviceActive: bgOk,
        streamActive: capturing,
        touchLastActive: capturing,
      ));
      _infoMessage = 'Connecting to live audio stream...';
    });
  }

  /// Person B: Disconnects from live stream.
  Future<void> stopListening() async {
    final sessionId = _activeSession?.sessionId;
    _isListening = false;
    _isTwoWayMicActive = false;
    _isMyMicMuted = false;
    _isLocalMuted = false;
    await _webRtcService.disconnectListener(sessionId);
    await _platformAudioService.stopAudioSession();
    await _syncMyConsentState(serviceActive: false, streamActive: false);
    notifyListeners();
  }

  void toggleLocalMute() {
    _isLocalMuted = !_isLocalMuted;
    _webRtcService.setLocalPlaybackMuted(_isLocalMuted);
    notifyListeners();
  }

  Future<void> toggleSpeakerphone() async {
    _speakerphoneOn = !_speakerphoneOn;
    _audioOutputRoute = _speakerphoneOn
        ? AudioOutputRoute.loudspeaker
        : AudioOutputRoute.earpiece;
    await _webRtcService.setAudioOutputRoute(_audioOutputRoute);
    await _platformAudioService.setNativeAudioRoute(_audioOutputRoute.name);
    notifyListeners();
  }

  Future<void> setAudioOutputRoute(AudioOutputRoute route) async {
    _audioOutputRoute = route;
    _speakerphoneOn = route == AudioOutputRoute.loudspeaker;
    await _webRtcService.setAudioOutputRoute(route);
    await _platformAudioService.setNativeAudioRoute(route.name);
    notifyListeners();
  }

  Future<bool> startVoiceCall() => _startCall(EchoCallType.voice);

  Future<bool> startVideoCall() => _startCall(EchoCallType.video);

  Future<bool> _startCall(EchoCallType callType) async {
    if (!_firebaseConfigured) {
      _errorMessage =
          'Voice and video calls require Firebase configuration.';
      notifyListeners();
      return false;
    }
    if (_callState.isActive) {
      _errorMessage = 'A call is already in progress.';
      notifyListeners();
      return false;
    }

    return _runGuarded(() async {
      final u = _user;
      final pair = _activePair;
      if (u == null || pair == null || !pair.isActive) {
        throw StateError('Sign in and pair before placing a call.');
      }
      if (await _platformAudioService.isExternalCallActive()) {
        throw StateError(
          'Cannot start an EchoLink call while another phone or VoIP call is active.',
        );
      }

      final micOk = await _platformAudioService.requestMicrophonePermission();
      await refreshPermissions();
      if (!micOk) {
        throw StateError('Microphone permission is required for calls.');
      }
      if (callType == EchoCallType.video) {
        final camOk = await _platformAudioService.requestCameraPermission();
        if (!camOk) {
          throw StateError('Camera permission is required for video calls.');
        }
      }
      await _platformAudioService.requestNotificationPermission();

      final partnerUid = pair.partnerUidForUid(u.uid);
      final partnerName = pair.partnerNameForUid(u.uid);
      final isVideo = callType == EchoCallType.video;

      final bgOk = await _platformAudioService.startVoiceForegroundSession(
        partnerName: partnerName,
        includeMicrophone: true,
        includeMediaPlayback: true,
        callType: callType.name,
        isMuted: false,
      );
      _diagnostics = _diagnostics.copyWith(backgroundServiceActive: bgOk);
      if (!kIsWeb &&
          defaultTargetPlatform == TargetPlatform.android &&
          !bgOk) {
        throw StateError(
          'Could not start Android call foreground service. Keep EchoLink open and grant microphone permission.',
        );
      }

      _callStartedMedia = true;
      _callState = EchoCallState.outgoing;
      _isCallMinimized = false;
      _isCameraEnabled = isVideo;
      _isFrontCamera = true;
      _isMyMicMuted = false;
      _isLocalMuted = false;
      _callDuration = Duration.zero;

      try {
        final created = await _callSignalingService.startCall(
          pairId: pair.pairId,
          callerUid: u.uid,
          calleeUid: partnerUid,
          callType: callType,
        );
        _activeCall = created;
        _callState = EchoCallState.ringing;
        _startRingTimeout(pair.pairId);
        unawaited(
            _platformAudioService.reportOutgoingCall(partnerName: partnerName));
        unawaited(
            _platformAudioService.setNativeAudioRoute(_audioOutputRoute.name));

        if (pair.transmitterUid == u.uid) {
          // Wait until callee accepts (call transitions to connecting) before publishing mic/camera.
        } else {
          // Wait for Person A's offer once Person A accepts.
          _waitForOfferAndJoinCall(
            pair: pair,
            uid: u.uid,
            includeVideo: isVideo,
            callId: created.callId,
          );
        }
      } catch (_) {
        await _failActiveCall(pair.pairId);
        rethrow;
      }
      notifyListeners();
    });
  }

  void _waitForOfferAndJoinCall({
    required PairConnection pair,
    required String uid,
    required bool includeVideo,
    required String callId,
  }) {
    _offerWaitSub?.cancel();
    _offerWaitSub = _webRtcService.watchPairSession(pair.pairId).listen((session) async {
      if (!_callState.isActive) {
        await _offerWaitSub?.cancel();
        _offerWaitSub = null;
        return;
      }
      if (session != null && session.isActive) {
        if (session.callId != callId) {
          return;
        }
        await _offerWaitSub?.cancel();
        _offerWaitSub = null;
        await _webRtcService.joinAsListener(
          session: session,
          listenerUid: uid,
          forceRelay: _forceRelayMode,
          sendLocalAudio: true,
          includeVideo: includeVideo,
        );
        _isListening = true;
        _isTwoWayMicActive = true;
        notifyListeners();
      }
    });
  }

  Future<bool> acceptIncomingCall() async {
    return _runGuarded(() async {
      final u = _user;
      final pair = _activePair;
      final call = _activeCall;
      if (u == null || pair == null || call == null) {
        throw StateError('No incoming call to accept.');
      }

      final micOk = await _platformAudioService.requestMicrophonePermission();
      await refreshPermissions();
      if (!micOk) {
        throw StateError('Microphone permission is required to accept.');
      }
      if (call.callType == EchoCallType.video) {
        final camOk = await _platformAudioService.requestCameraPermission();
        if (!camOk) {
          throw StateError('Camera permission is required for video calls.');
        }
      }
      await _platformAudioService.requestNotificationPermission();

      final isVideo = call.callType == EchoCallType.video;
      final bgOk = await _platformAudioService.startVoiceForegroundSession(
        partnerName: pair.partnerNameForUid(u.uid),
        includeMicrophone: true,
        includeMediaPlayback: true,
        callType: call.callType.name,
        isMuted: false,
      );
      _diagnostics = _diagnostics.copyWith(backgroundServiceActive: bgOk);

      _stopRingTimeout();
      _callStartedMedia = true;
      _callState = EchoCallState.connecting;
      _isCallMinimized = false;
      _isCameraEnabled = isVideo;
      _isFrontCamera = true;
      _isMyMicMuted = false;
      _isLocalMuted = false;
      _callDuration = Duration.zero;
      unawaited(_platformAudioService.setNativeAudioRoute(_audioOutputRoute.name));

      try {
        await _callSignalingService.updateCallState(
          pairId: pair.pairId,
          callState: EchoCallState.connecting,
        );

        if (pair.transmitterUid == u.uid) {
          await _webRtcService.startTransmitterSession(
            pair: pair,
            transmitterUid: u.uid,
            forceRelay: _forceRelayMode,
            includeVideo: isVideo,
            callId: call.callId,
          );
          _isSharing = true;
        } else {
          final session = _activeSession;
          if (session != null &&
              session.isActive &&
              session.callId == call.callId) {
            await _webRtcService.joinAsListener(
              session: session,
              listenerUid: u.uid,
              forceRelay: _forceRelayMode,
              sendLocalAudio: true,
              includeVideo: isVideo,
            );
            _isListening = true;
            _isTwoWayMicActive = true;
          } else {
            _waitForOfferAndJoinCall(
              pair: pair,
              uid: u.uid,
              includeVideo: isVideo,
              callId: call.callId,
            );
          }
        }
      } catch (_) {
        await _failActiveCall(pair.pairId);
        rethrow;
      }
      notifyListeners();
    });
  }

  Future<void> rejectIncomingCall() async {
    final pair = _activePair;
    if (pair != null) {
      try {
        await _callSignalingService.updateCallState(
          pairId: pair.pairId,
          callState: EchoCallState.rejected,
        );
      } catch (_) {}
    }
    await _cleanupLocalCallMedia();
    _callState = EchoCallState.idle;
    notifyListeners();
  }

  Future<void> endActiveCall() async {
    final pair = _activePair;
    if (pair != null) {
      try {
        await _callSignalingService.updateCallState(
          pairId: pair.pairId,
          callState: EchoCallState.ended,
        );
      } catch (_) {}
    }
    await _cleanupLocalCallMedia();
    _callState = EchoCallState.idle;
    _isCallMinimized = false;
    notifyListeners();
  }

  void _startRingTimeout(String pairId) {
    _ringTimeoutTimer?.cancel();
    _ringTimeoutTimer = Timer(_ringTimeout, () async {
      if (_callState != EchoCallState.ringing &&
          _callState != EchoCallState.incoming) {
        return;
      }
      await _cleanupLocalCallMedia();
      _callState = EchoCallState.missed;
      _infoMessage = 'Missed call.';
      try {
        await _callSignalingService.updateCallState(
          pairId: pairId,
          callState: EchoCallState.missed,
        );
      } catch (_) {}
      notifyListeners();
    });
  }

  void _stopRingTimeout() {
    _ringTimeoutTimer?.cancel();
    _ringTimeoutTimer = null;
  }

  void _stopCallFailureGraceTimer() {
    _callFailureGraceTimer?.cancel();
    _callFailureGraceTimer = null;
  }

  Future<void> _failActiveCall(String pairId) async {
    _stopRingTimeout();
    await _cleanupLocalCallMedia();
    _callState = EchoCallState.failed;
    try {
      await _callSignalingService.updateCallState(
        pairId: pairId,
        callState: EchoCallState.failed,
      );
    } catch (_) {}
    notifyListeners();
  }

  Future<void> _clearCachedLocationData(String? pairId) async {
    _remoteCurrentLocation = null;
    _remoteLocationHistory = const [];
    _mapLocationError = null;
    if (pairId != null) {
      try {
        await _locationSyncService.clearLocalCache(pairId);
      } catch (_) {}
    }
  }

  Future<void> _cleanupLocalCallMedia() async {
    _stopRingTimeout();
    _stopCallDurationTimer();
    _stopCallFailureGraceTimer();
    await _offerWaitSub?.cancel();
    _offerWaitSub = null;
    final shouldStopMedia = _callStartedMedia;
    _callStartedMedia = false;
    if (shouldStopMedia) {
      final sessionId = _activeSession?.sessionId ?? _activePair?.pairId;
      if (_isSharing) {
        _isSharing = false;
        await _webRtcService.stopTransmitterSession(sessionId,
            stopReason: 'call_ended');
      } else if (_isListening) {
        _isListening = false;
        _isTwoWayMicActive = false;
        await _webRtcService.disconnectListener(sessionId);
      } else {
        await _webRtcService.disposeSession();
      }
      _isMyMicMuted = false;
      _isLocalMuted = false;
      await _platformAudioService.stopAudioSession();
      _diagnostics = _diagnostics.copyWith(backgroundServiceActive: false);
    }
    _isCameraEnabled = false;
  }

  Future<void> toggleCamera() async {
    _isCameraEnabled = !_isCameraEnabled;
    await _webRtcService.setCameraEnabled(_isCameraEnabled);
    notifyListeners();
  }

  Future<void> switchCamera() async {
    await _webRtcService.switchCamera();
    _isFrontCamera = _webRtcService.isUsingFrontCamera;
    notifyListeners();
  }

  Future<bool> resumeHeldCall() async {
    if (await _platformAudioService.isExternalCallActive()) {
      _errorMessage =
          'Another phone or VoIP call is still active. Finish it before resuming.';
      notifyListeners();
      return false;
    }
    final reactivated = await _platformAudioService.reactivateAudioSession(
      isTransmitter: _isSharing || _isTwoWayMicActive,
    );
    await _webRtcService.handleInterruptionEnded(
      shouldResume: reactivated,
      sessionReactivated: reactivated,
      isTransmitter: _isSharing || _isTwoWayMicActive,
    );
    if (reactivated) {
      _callState = EchoCallState.connected;
      _webRtcService.resumeVideoFromBackground();
      _infoMessage = 'EchoLink call resumed.';
    }
    notifyListeners();
    return reactivated;
  }

  void minimizeCall() {
    _isCallMinimized = true;
    notifyListeners();
  }

  void restoreCall() {
    _isCallMinimized = false;
    notifyListeners();
  }

  void _startCallDurationTimer() {
    _callDurationTimer?.cancel();
    _callDurationTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _callDuration += const Duration(seconds: 1);
      if (_callDuration.inSeconds % 60 == 0 && _callState.isActive) {
        final pairId = _activePair?.pairId;
        if (pairId != null) {
          unawaited(_callSignalingService
              .updateCallState(pairId: pairId, callState: _callState)
              .catchError((_) {}));
        }
      }
      notifyListeners();
    });
  }

  void _stopCallDurationTimer() {
    _callDurationTimer?.cancel();
    _callDurationTimer = null;
    _callDuration = Duration.zero;
  }

  void setForceRelayMode(bool enabled) {
    _forceRelayMode = enabled;
    _diagnostics = _diagnostics.copyWith(relayOnlyMode: enabled);
    notifyListeners();
  }

  Future<void> setAllowPartnerTones(bool enabled) async {
    final u = _user;
    final pair = _activePair;
    if (u == null || pair == null || !pair.isActive) return;
    _allowPartnerTones = enabled;
    if (!enabled) {
      _notificationPermissionDeniedForTones = false;
    }
    notifyListeners();
    if (enabled) {
      await ensurePingNotificationsInitialized();
      final granted = await requestNotificationPermission();
      _notificationPermissionDeniedForTones = !granted;
      if (!granted) {
        _setPingStatus(
          'Notifications are blocked. Open Settings to allow background partner tones.',
        );
      } else {
        unawaited(_partnerPingService.registerPushToken(
          pairId: pair.pairId,
          uid: u.uid,
          forceApnsRetry: true,
        ));
      }
      notifyListeners();
    }
    try {
      await _partnerPingService.setAllowPartnerTones(
        pairId: pair.pairId,
        uid: u.uid,
        enabled: enabled,
      );
    } catch (e) {
      _setPingStatus('Could not update preference: $e');
    }
  }

  void _setPingStatus(String? message) {
    _pingStatusTimer?.cancel();
    _pingStatusTimer = null;
    _pingStatusMessage = message;
    if (message != null) {
      _pingStatusTimer = Timer(const Duration(seconds: 4), () {
        _pingStatusMessage = null;
        notifyListeners();
      });
    }
    notifyListeners();
  }

  Future<void> _loadAndRegisterPushTokens(String pairId, String uid) async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      final cfg = await _partnerPingService.loadMyBarkConfig(
        pairId: pairId,
        uid: uid,
      );
      _barkKey = cfg.barkKey;
      _barkSound = cfg.sound;
      _barkTimeSensitive = cfg.timeSensitive;
      final wp = await _partnerPingService.fetchWebPushStatus(pairId: pairId);
      _webPushEnabled = wp.enabled;
      notifyListeners();
    }
    await _partnerPingService.registerPushToken(pairId: pairId, uid: uid);
  }

  Future<void> refreshWebPushStatus() async {
    final pair = _activePair;
    if (pair == null || !pair.isActive) return;
    final wp =
        await _partnerPingService.fetchWebPushStatus(pairId: pair.pairId);
    _webPushEnabled = wp.enabled;
    notifyListeners();
  }

  Future<String?> generateWebPushPairCode() async {
    final pair = _activePair;
    if (pair == null || !pair.isActive) return 'Sign in and pair first.';
    try {
      final res =
          await _partnerPingService.createWebPushPairCode(pairId: pair.pairId);
      _webPushPairCode = res.code;
      _webPushSetupUrl = res.setupUrl;
      _webPushCodeExpiresAt = res.expiresAt;
      notifyListeners();
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  Future<void> disconnectWebPush() async {
    final pair = _activePair;
    if (pair == null) return;
    await _partnerPingService.disconnectWebPush(pairId: pair.pairId);
    _webPushEnabled = false;
    _webPushPairCode = null;
    _webPushSetupUrl = null;
    _webPushCodeExpiresAt = null;
    _setPingStatus('Safari Web Push disconnected.');
  }

  Future<String?> saveBarkRelayConfig({
    required String barkKey,
    String? sound,
    bool timeSensitive = false,
  }) async {
    final u = _user;
    final pair = _activePair;
    if (u == null || pair == null || !pair.isActive) {
      return 'Sign in and pair first.';
    }
    try {
      await _partnerPingService.saveBarkConfig(
        pairId: pair.pairId,
        uid: u.uid,
        barkKey: barkKey,
        sound: sound,
        timeSensitive: timeSensitive,
      );
      final trimmedKey = barkKey.trim();
      final trimmedSound = sound?.trim();
      _barkKey = trimmedKey.isEmpty ? null : trimmedKey;
      _barkSound =
          (trimmedSound == null || trimmedSound.isEmpty) ? null : trimmedSound;
      _barkTimeSensitive = timeSensitive;
      _setPingStatus(
        _barkKey == null ? 'Bark relay cleared.' : 'Bark relay saved.',
      );
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  Future<String> sendBarkTestAlert({
    required String barkKey,
    String? sound,
    bool timeSensitive = false,
  }) async {
    try {
      final msg = await _partnerPingService.sendTestBarkAlert(
        barkKey: barkKey,
        sound: sound,
        timeSensitive: timeSensitive,
      );
      _setPingStatus(msg);
      return msg;
    } catch (e) {
      final msg = 'Test failed: $e';
      _setPingStatus(msg);
      return msg;
    }
  }

  Future<void> sendPartnerTone() async {
    final u = _user;
    final pair = _activePair;
    if (u == null || pair == null || !pair.isActive) {
      _setPingStatus('Failed: Sign in and pair first.');
      return;
    }
    if (!_partnerAllowsTones) {
      _setPingStatus('Failed: Partner has disabled tones.');
      return;
    }
    try {
      final result = await _partnerPingService.sendTone(
        pairId: pair.pairId,
        senderUid: u.uid,
        targetUid: pair.partnerUidForUid(u.uid),
        onStatusFeedback: _setPingStatus,
      );
      _setPingStatus(result);
    } catch (e) {
      final raw = e.toString();
      if (raw.contains('permission-denied')) {
        _setPingStatus('Failed: Partner tones disabled or wait 5 seconds.');
      } else {
        _setPingStatus('Failed: $raw');
      }
    }
  }

  Future<void> _stopAllMediaOnUnpair([PairConnection? previousPair]) async {
    _isSharing = false;
    _isListening = false;
    _isLocalMuted = false;
    _callStartedMedia = false;
    await _offerWaitSub?.cancel();
    _offerWaitSub = null;
    await _locationControlSub?.cancel();
    _locationControlSub = null;
    final u = _user;
    final pair = previousPair ?? _activePair;
    if (u != null && pair != null) {
      unawaited(_partnerPingService.deletePushToken(
        pairId: pair.pairId,
        uid: u.uid,
      ));
    }
    await _partnerPingService.stopListening();
    await _webRtcService.disposeSession();
    await _platformAudioService.stopAudioSession();
    await stopLocationSharing();
    await _clearCachedLocationData(pair?.pairId);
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
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _quotaTimer?.cancel();
    _callDurationTimer?.cancel();
    _ringTimeoutTimer?.cancel();
    _callFailureGraceTimer?.cancel();
    _pingStatusTimer?.cancel();
    _authSub?.cancel();
    _pairSub?.cancel();
    _sessionSub?.cancel();
    _callSub?.cancel();
    _myConsentSub?.cancel();
    _partnerConsentSub?.cancel();
    _micRequestsSub?.cancel();
    _offerWaitSub?.cancel();
    _locationControlSub?.cancel();
    _diagSub?.cancel();
    _webRtcService.disposeSession();
    super.dispose();
  }
}
