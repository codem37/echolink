import 'dart:async';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../../core/config/webrtc_config.dart';
import '../../models/pairing_models.dart';
import '../../models/session_models.dart';
import '../../models/turn_quota_status.dart';
import 'turn_credential_service.dart';

/// Manages real-time, consent-based WebRTC audio sessions over Firestore signaling.
///
/// Uses a deterministic `sessions/{pairId}` document so neither Person A nor
/// Person B needs a Firestore composite index, while `sessionNonce` isolates
/// ICE candidates per sharing session. Audio is never recorded or saved.
class WebRtcAudioService {
  WebRtcAudioService({
    FirebaseFirestore? firestore,
    TurnCredentialService? turnCredentialService,
    Future<String?> Function()? getFirebaseIdToken,
  })  : _db = firestore,
        _turnService = turnCredentialService ?? TurnCredentialService(),
        _getFirebaseIdToken = getFirebaseIdToken;

  final FirebaseFirestore? _db;
  final TurnCredentialService _turnService;
  final Future<String?> Function()? _getFirebaseIdToken;

  RTCPeerConnection? _peerConnection;
  MediaStream? _localStream;
  MediaStream? _remoteStream;
  final RTCVideoRenderer localRenderer = RTCVideoRenderer();
  final RTCVideoRenderer remoteRenderer = RTCVideoRenderer();
  bool _renderersInitialized = false;
  bool _videoCallActive = false;
  bool _localCameraEnabled = true;
  bool _usingFrontCamera = true;
  bool _pausedVideoForBackground = false;
  final List<RTCRtpSender> _localSenders = [];
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _sessionSub;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _iceSub;
  Timer? _heartbeatTimer;
  final List<RTCIceCandidate> _pendingRemoteCandidates = [];
  bool _remoteDescriptionSet = false;
  bool _localMuted = false;
  bool _manualMicMuted = false;
  bool _interruptionPausedMic = false;
  bool _speakerphoneOn = true;
  String? _lastHandledOfferSdp;
  String? _activePairId;
  bool _restartingIce = false;

  final _diagnosticsController =
      StreamController<ConnectionDiagnostics>.broadcast();
  ConnectionDiagnostics _diagnostics = const ConnectionDiagnostics.initial();

  Stream<ConnectionDiagnostics> get diagnosticsStream =>
      _diagnosticsController.stream;
  ConnectionDiagnostics get currentDiagnostics => _diagnostics;
  bool get isLocalMuted => _localMuted;
  bool get isManualMicMuted => _manualMicMuted;
  bool get isInterruptionPausedMic => _interruptionPausedMic;
  bool get isSpeakerphoneOn => _speakerphoneOn;
  bool get isTurnEndpointConfigured => _turnService.isConfigured;
  TurnFetchDiagnostics get lastTurnDiagnostics => _turnService.lastDiagnostics;

  Future<TurnQuotaStatus?> fetchTurnStatus() {
    final tokenGetter = _getFirebaseIdToken ?? () async => null;
    return _turnService.fetchTurnStatus(getFirebaseIdToken: tokenGetter);
  }

  /// Pre-fetches TURN credentials so Connection Status displays the verified
  /// TURN server count and transport protocols (UDP/TCP/TLS) before a call.
  Future<void> warmTurnCredentials() async {
    final tokenGetter = _getFirebaseIdToken ?? () async => null;
    await _turnService.getIceServers(
      getFirebaseIdToken: tokenGetter,
      requireTurn: false,
    );
    final diag = _turnService.lastDiagnostics;
    _updateDiagnostics(
      _diagnostics.copyWith(
        turnServersCount: diag.parsedTurnServersCount,
      ),
    );
  }

  void _updateDiagnostics(ConnectionDiagnostics next) {
    _diagnostics = next;
    if (!_diagnosticsController.isClosed) {
      _diagnosticsController.add(next);
    }
  }

  String _generateNonce() {
    final rng = Random.secure();
    final bytes = List<int>.generate(12, (_) => rng.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  /// Watches the deterministic signaling document `sessions/{pairId}`.
  Stream<LiveAudioSession?> watchPairSession(String pairId) {
    final db = _db;
    if (db == null) {
      return Stream<LiveAudioSession?>.value(null);
    }
    return db.collection('sessions').doc(pairId).snapshots().map((snap) {
      if (!snap.exists || snap.data() == null) return null;
      return _sessionFromDoc(snap);
    });
  }

  Future<Map<String, dynamic>> _prepareIceConfig({
    required bool forceRelay,
  }) async {
    final tokenGetter = _getFirebaseIdToken ?? () async => null;
    final dynamicServers = await _turnService.getIceServers(
      getFirebaseIdToken: tokenGetter,
      requireTurn: forceRelay,
    );
    final turnCount = _turnService.lastDiagnostics.parsedTurnServersCount;
    _updateDiagnostics(
      _diagnostics.copyWith(
        phase: WebRtcConnectionPhase.connecting,
        relayOnlyMode: forceRelay,
        turnServersCount: turnCount,
        clearError: true,
      ),
    );
    return WebRtcConfig.buildIceConfiguration(
      dynamicIceServers: dynamicServers,
      forceRelay: forceRelay,
    );
  }

  /// Person A: Captures microphone audio, creates WebRTC offer, and publishes
  /// signaling metadata to `sessions/{pairId}`.
  Future<String> startTransmitterSession({
    required PairConnection pair,
    required String transmitterUid,
    bool forceRelay = false,
    bool includeVideo = false,
    String? callId,
  }) async {
    final db = _db;
    if (db == null) {
      throw StateError(
        'Firebase is not configured. Configure Firebase to stream live WebRTC audio.',
      );
    }
    if (pair.transmitterUid != transmitterUid) {
      throw StateError('Only Person A can start microphone sharing.');
    }

    await disposeSession();
    _activePairId = pair.pairId;
    _manualMicMuted = false;
    _interruptionPausedMic = false;
    _videoCallActive = includeVideo;
    _localCameraEnabled = includeVideo;
    _usingFrontCamera = true;
    _pausedVideoForBackground = false;

    if (includeVideo) {
      await _ensureVideoRenderers();
    }

    final iceConfig = await _prepareIceConfig(forceRelay: forceRelay);

    final sessionRef = db.collection('sessions').doc(pair.pairId);
    final sessionNonce = _generateNonce();
    int iceGeneration = 1;
    final now = DateTime.now();
    const heartbeatTtl = Duration(minutes: 3);
    final expiresAt = now.add(heartbeatTtl);

    // Acquire microphone (and camera for video calls) only on explicit user action.
    _localStream = await navigator.mediaDevices.getUserMedia(<String, dynamic>{
      'audio': <String, dynamic>{
        'echoCancellation': true,
        'noiseSuppression': true,
        'autoGainControl': true,
      },
      'video': includeVideo
          ? <String, dynamic>{
              'facingMode': 'user',
              'width': <String, dynamic>{'ideal': 640},
              'height': <String, dynamic>{'ideal': 480},
            }
          : false,
    });
    if (includeVideo && _renderersInitialized) {
      localRenderer.srcObject = _localStream;
    }

    final pc = await createPeerConnection(iceConfig);
    _peerConnection = pc;
    _remoteDescriptionSet = false;
    _pendingRemoteCandidates.clear();

    _localSenders.clear();
    for (final track in _localStream!.getTracks()) {
      final sender = await pc.addTrack(track, _localStream!);
      _localSenders.add(sender);
    }

    pc.onTrack = (RTCTrackEvent event) async {
      if (event.streams.isNotEmpty) {
        _remoteStream = event.streams.first;
        if (_videoCallActive && _renderersInitialized) {
          remoteRenderer.srcObject = _remoteStream;
        }
      }
      if (event.track.kind == 'audio') {
        event.track.enabled = !_localMuted;
        await _applySpeakerphoneRoute();
      }
    };

    pc.onIceCandidate = (candidate) {
      if (candidate.candidate == null) return;
      sessionRef.collection('transmitterIce').add(<String, dynamic>{
        'sessionNonce': sessionNonce,
        'iceGeneration': iceGeneration,
        'candidate': candidate.candidate,
        'sdpMid': candidate.sdpMid,
        'sdpMLineIndex': candidate.sdpMLineIndex,
        'createdAt': FieldValue.serverTimestamp(),
      });
    };

    _attachConnectionListeners(
      pc,
      sessionRef: sessionRef,
      sessionNonce: sessionNonce,
      isTransmitter: true,
    );

    final offer = await pc.createOffer(<String, dynamic>{
      'offerToReceiveAudio': true,
      'offerToReceiveVideo': includeVideo,
    });
    await pc.setLocalDescription(offer);

    await sessionRef.set(<String, dynamic>{
      'sessionId': pair.pairId,
      'pairId': pair.pairId,
      'sessionNonce': sessionNonce,
      'iceGeneration': iceGeneration,
      if (callId != null) 'callId': callId,
      'memberUids': pair.memberUids,
      'transmitterUid': pair.transmitterUid,
      'listenerUid': pair.listenerUid,
      'status': SessionStatus.sharing.name,
      'listenerConnected': false,
      'offer': <String, dynamic>{
        'sdp': offer.sdp,
        'type': offer.type,
      },
      'answer': null,
      'createdAt': Timestamp.fromDate(now),
      'expiresAt': Timestamp.fromDate(expiresAt),
      'lastUpdatedAt': FieldValue.serverTimestamp(),
    });

    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      unawaited(sessionRef.update(<String, dynamic>{
        'expiresAt': Timestamp.fromDate(DateTime.now().add(heartbeatTtl)),
        'lastUpdatedAt': FieldValue.serverTimestamp(),
      }).catchError((_) {}));
    });

    // Listen for Person B's SDP answer or two-way renegotiation requests matching this sessionNonce.
    String? lastAnswerSdp;
    String? lastRenegotiateNonce;
    bool sawListenerConnected = false;
    _sessionSub = sessionRef.snapshots().listen((snap) async {
      final data = snap.data();
      if (data == null || data['sessionNonce'] != sessionNonce) return;
      final listenerConnected = data['listenerConnected'] as bool? ?? false;
      if (listenerConnected) {
        sawListenerConnected = true;
      } else if (sawListenerConnected) {
        sawListenerConnected = false;
        _updateDiagnostics(
          _diagnostics.copyWith(
            phase: WebRtcConnectionPhase.disconnected,
            lastError: 'Partner disconnected.',
          ),
        );
        // Send a fresh offer so a rejoining listener does not answer an already-stable connection.
        try {
          iceGeneration++;
          final freshOffer = await pc.createOffer(<String, dynamic>{
            'iceRestart': true,
            'offerToReceiveAudio': true,
            'offerToReceiveVideo': includeVideo,
          });
          await pc.setLocalDescription(freshOffer);
          lastAnswerSdp = null;
          _remoteDescriptionSet = false;
          _pendingRemoteCandidates.clear();
          await sessionRef.update(<String, dynamic>{
            'offer': <String, dynamic>{
              'sdp': freshOffer.sdp,
              'type': freshOffer.type,
            },
            'answer': null,
            'iceGeneration': iceGeneration,
            'lastUpdatedAt': FieldValue.serverTimestamp(),
          });
        } catch (_) {}
      }
      final answerMap = data['answer'] as Map<String, dynamic>?;
      final answerSdp = answerMap?['sdp'] as String?;
      if (answerMap != null &&
          answerSdp != null &&
          answerSdp != lastAnswerSdp &&
          pc.signalingState == RTCSignalingState.RTCSignalingStateHaveLocalOffer) {
        lastAnswerSdp = answerSdp;
        final answer = RTCSessionDescription(
          answerSdp,
          answerMap['type'] as String?,
        );
        await pc.setRemoteDescription(answer);
        _remoteDescriptionSet = true;
        for (final candidate in _pendingRemoteCandidates) {
          try {
            await pc.addCandidate(candidate);
          } catch (_) {}
        }
        _pendingRemoteCandidates.clear();
      }

      final renegotiateNonce = data['renegotiateNonce'] as String?;
      if (renegotiateNonce != null && renegotiateNonce != lastRenegotiateNonce) {
        lastRenegotiateNonce = renegotiateNonce;
        try {
          iceGeneration++;
          final nextOffer = await pc.createOffer(<String, dynamic>{
            'iceRestart': true,
            'offerToReceiveAudio': true,
            'offerToReceiveVideo': includeVideo,
          });
          await pc.setLocalDescription(nextOffer);
          lastAnswerSdp = null;
          _remoteDescriptionSet = false;
          _pendingRemoteCandidates.clear();
          await sessionRef.update(<String, dynamic>{
            'offer': <String, dynamic>{
              'sdp': nextOffer.sdp,
              'type': nextOffer.type,
            },
            'answer': null,
            'iceGeneration': iceGeneration,
            'lastUpdatedAt': FieldValue.serverTimestamp(),
          });
        } catch (_) {}
      }
    });

    // Listen for Person B's ICE candidates matching this sessionNonce and iceGeneration.
    _iceSub = sessionRef
        .collection('listenerIce')
        .snapshots()
        .listen((snap) async {
      for (final change in snap.docChanges) {
        if (change.type != DocumentChangeType.added) continue;
        final d = change.doc.data();
        if (d == null || d['sessionNonce'] != sessionNonce) continue;
        final candidateGen = (d['iceGeneration'] as int?) ?? 1;
        if (candidateGen < iceGeneration) continue;
        final candidate = RTCIceCandidate(
          d['candidate'] as String?,
          d['sdpMid'] as String?,
          d['sdpMLineIndex'] as int?,
        );
        if (_remoteDescriptionSet) {
          try {
            await pc.addCandidate(candidate);
          } catch (_) {}
        } else {
          _pendingRemoteCandidates.add(candidate);
        }
      }
    });

    return pair.pairId;
  }

  /// Person B: Joins an active session published by Person A and receives audio.
  /// Only captures Person B's microphone when [sendLocalAudio] is explicitly true.
  Future<void> joinAsListener({
    required LiveAudioSession session,
    required String listenerUid,
    bool forceRelay = false,
    bool sendLocalAudio = false,
    bool includeVideo = false,
  }) async {
    final db = _db;
    if (db == null) {
      throw StateError(
        'Firebase is not configured. Configure Firebase to listen to live audio.',
      );
    }
    if (session.listenerUid != listenerUid) {
      throw StateError('Only the paired listener can join this session.');
    }

    await disposeSession();
    _activePairId = session.pairId;
    _localMuted = false;
    _interruptionPausedMic = false;
    _videoCallActive = includeVideo;
    _localCameraEnabled = includeVideo;
    _usingFrontCamera = true;
    _pausedVideoForBackground = false;
    if (includeVideo) {
      await _ensureVideoRenderers();
    }

    final iceConfig = await _prepareIceConfig(forceRelay: forceRelay);

    final sessionRef = db.collection('sessions').doc(session.pairId);
    debugPrint(
      '[EchoLink Firestore] op=get path=sessions/${session.pairId} '
      'authUid=$listenerUid pairId=${session.pairId}',
    );
    final DocumentSnapshot<Map<String, dynamic>> snap;
    try {
      snap = await sessionRef.get();
    } on FirebaseException catch (e) {
      debugPrint(
        '[EchoLink Firestore] DENIED op=get path=sessions/${session.pairId} '
        'authUid=$listenerUid code=${e.code} message=${e.message}',
      );
      rethrow;
    }
    final data = snap.data();
    if (data == null) {
      throw StateError('Live session no longer exists.');
    }
    var activeData = data;
    final sessionNonce = activeData['sessionNonce'] as String? ?? '';
    var offerMap = activeData['offer'] as Map<String, dynamic>?;
    var initialOfferSdp = offerMap?['sdp'] as String?;
    if (offerMap == null || initialOfferSdp == null) {
      throw StateError('Person A has not published an audio offer yet.');
    }

    // If a previous listener was killed without disconnecting (answer/listenerConnected still set),
    // request a fresh iceRestart offer so we don't answer an already-stable connection or reuse old ICE.
    if (activeData['answer'] != null ||
        (activeData['listenerConnected'] as bool? ?? false)) {
      final prevGen = (activeData['iceGeneration'] as int?) ?? 1;
      await sessionRef.update(<String, dynamic>{
        'renegotiateNonce': _generateNonce(),
        'answer': null,
        'lastUpdatedAt': FieldValue.serverTimestamp(),
      });
      try {
        final refreshedSnap = await sessionRef
            .snapshots()
            .firstWhere((s) {
              final d = s.data();
              if (d == null || d['sessionNonce'] != sessionNonce) return true;
              final nextGen = (d['iceGeneration'] as int?) ?? 1;
              final nextOffer = d['offer'] as Map<String, dynamic>?;
              return nextGen > prevGen && nextOffer?['sdp'] != null;
            })
            .timeout(const Duration(seconds: 10));
        final refreshed = refreshedSnap.data();
        if (refreshed != null && refreshed['sessionNonce'] == sessionNonce) {
          activeData = refreshed;
          offerMap = activeData['offer'] as Map<String, dynamic>?;
          initialOfferSdp = offerMap?['sdp'] as String?;
        }
      } catch (_) {}
    }

    if (offerMap == null || initialOfferSdp == null) {
      throw StateError('Person A has not published an audio offer yet.');
    }
    int iceGeneration = (activeData['iceGeneration'] as int?) ?? 1;

    final pc = await createPeerConnection(iceConfig);
    _peerConnection = pc;
    _remoteDescriptionSet = false;
    _pendingRemoteCandidates.clear();
    _lastHandledOfferSdp = initialOfferSdp;

    if (sendLocalAudio || includeVideo) {
      _localStream = await navigator.mediaDevices.getUserMedia(<String, dynamic>{
        'audio': sendLocalAudio
            ? <String, dynamic>{
                'echoCancellation': true,
                'noiseSuppression': true,
                'autoGainControl': true,
              }
            : false,
        'video': includeVideo
            ? <String, dynamic>{
                'facingMode': 'user',
                'width': <String, dynamic>{'ideal': 640},
                'height': <String, dynamic>{'ideal': 480},
              }
            : false,
      });
      if (includeVideo && _renderersInitialized) {
        localRenderer.srcObject = _localStream;
      }
      _localSenders.clear();
      for (final track in _localStream!.getTracks()) {
        final sender = await pc.addTrack(track, _localStream!);
        _localSenders.add(sender);
      }
    }

    pc.onTrack = (RTCTrackEvent event) async {
      if (event.streams.isNotEmpty) {
        _remoteStream = event.streams.first;
        if (_videoCallActive && _renderersInitialized) {
          remoteRenderer.srcObject = _remoteStream;
        }
      }
      if (event.track.kind == 'audio') {
        event.track.enabled = !_localMuted;
        await _applySpeakerphoneRoute();
      }
    };

    pc.onIceCandidate = (candidate) {
      if (candidate.candidate == null) return;
      debugPrint(
        '[EchoLink Firestore] op=create path=sessions/${session.pairId}/listenerIce '
        'authUid=$listenerUid pairId=${session.pairId}',
      );
      sessionRef.collection('listenerIce').add(<String, dynamic>{
        'sessionNonce': sessionNonce,
        'iceGeneration': iceGeneration,
        'candidate': candidate.candidate,
        'sdpMid': candidate.sdpMid,
        'sdpMLineIndex': candidate.sdpMLineIndex,
        'createdAt': FieldValue.serverTimestamp(),
      }).catchError((Object e) {
        debugPrint(
          '[EchoLink Firestore] DENIED op=create '
          'path=sessions/${session.pairId}/listenerIce authUid=$listenerUid err=$e',
        );
        throw e;
      });
    };

    _attachConnectionListeners(
      pc,
      sessionRef: sessionRef,
      sessionNonce: sessionNonce,
      isTransmitter: false,
    );

    final offer = RTCSessionDescription(
      initialOfferSdp,
      offerMap['type'] as String?,
    );
    await pc.setRemoteDescription(offer);
    _remoteDescriptionSet = true;

    final answer = await pc.createAnswer(<String, dynamic>{
      'offerToReceiveAudio': true,
      'offerToReceiveVideo': includeVideo,
    });
    await pc.setLocalDescription(answer);

    debugPrint(
      '[EchoLink Firestore] op=update path=sessions/${session.pairId} '
      'authUid=$listenerUid pairId=${session.pairId} '
      'txUid=${session.transmitterUid} rxUid=${session.listenerUid}',
    );
    try {
      await sessionRef.update(<String, dynamic>{
        'answer': <String, dynamic>{
          'sdp': answer.sdp,
          'type': answer.type,
        },
        'listenerConnected': true,
        'status': SessionStatus.connected.name,
        'lastUpdatedAt': FieldValue.serverTimestamp(),
      });
    } on FirebaseException catch (e) {
      debugPrint(
        '[EchoLink Firestore] DENIED op=update path=sessions/${session.pairId} '
        'authUid=$listenerUid code=${e.code} message=${e.message}',
      );
      rethrow;
    }

    await _applySpeakerphoneRoute();

    // Listen for Person A's ICE candidates matching this sessionNonce.
    _iceSub = sessionRef
        .collection('transmitterIce')
        .snapshots()
        .listen((snap) async {
      for (final change in snap.docChanges) {
        if (change.type != DocumentChangeType.added) continue;
        final d = change.doc.data();
        if (d == null || d['sessionNonce'] != sessionNonce) continue;
        final candidateGen = (d['iceGeneration'] as int?) ?? 1;
        if (candidateGen < iceGeneration) continue;
        final candidate = RTCIceCandidate(
          d['candidate'] as String?,
          d['sdpMid'] as String?,
          d['sdpMLineIndex'] as int?,
        );
        try {
          await pc.addCandidate(candidate);
        } catch (_) {}
      }
    });

    // Handle stop, sessionNonce rotation, or ICE-restart offer updates.
    _sessionSub = sessionRef.snapshots().listen((snap) async {
      final updated = snap.data();
      if (updated == null) return;
      final statusStr = updated['status'] as String? ?? 'stopped';
      if (statusStr == SessionStatus.stopped.name ||
          updated['sessionNonce'] != sessionNonce) {
        await disposeSession();
        return;
      }

      final nextGen = updated['iceGeneration'] as int?;
      if (nextGen != null && nextGen > iceGeneration) {
        iceGeneration = nextGen;
      }
      final nextOffer = updated['offer'] as Map<String, dynamic>?;
      final nextSdp = nextOffer?['sdp'] as String?;
      if (nextOffer != null &&
          nextSdp != null &&
          nextSdp != _lastHandledOfferSdp) {
        _lastHandledOfferSdp = nextSdp;
        await pc.setRemoteDescription(
          RTCSessionDescription(nextSdp, nextOffer['type'] as String?),
        );
        final nextAnswer = await pc.createAnswer(<String, dynamic>{
          'offerToReceiveAudio': true,
          'offerToReceiveVideo': false,
        });
        await pc.setLocalDescription(nextAnswer);
        await sessionRef.update(<String, dynamic>{
          'answer': <String, dynamic>{
            'sdp': nextAnswer.sdp,
            'type': nextAnswer.type,
          },
          'lastUpdatedAt': FieldValue.serverTimestamp(),
        });
      }
    });
  }

  /// Person A or B: Explicitly mutes/unmutes local microphone without stopping
  /// the session or affecting the partner's microphone.
  void setManualMicMuted(bool muted) {
    _manualMicMuted = muted;
    final effectiveEnabled = !_manualMicMuted && !_interruptionPausedMic;
    final tracks = _localStream?.getAudioTracks() ?? const [];
    for (final track in tracks) {
      track.enabled = effectiveEnabled;
    }
  }

  /// Person B: Enables local microphone transmission on an active two-way session.
  Future<void> enableListenerMicrophone(String pairId) async {
    final pc = _peerConnection;
    final db = _db;
    if (pc == null || db == null) {
      throw StateError('No active voice session to attach microphone.');
    }
    _manualMicMuted = false;
    if (_localStream == null) {
      _localStream = await navigator.mediaDevices.getUserMedia(<String, dynamic>{
        'audio': <String, dynamic>{
          'echoCancellation': true,
          'noiseSuppression': true,
          'autoGainControl': true,
        },
        'video': false,
      });
      _localSenders.clear();
      for (final track in _localStream!.getAudioTracks()) {
        final sender = await pc.addTrack(track, _localStream!);
        _localSenders.add(sender);
      }
      await db.collection('sessions').doc(pairId).update(<String, dynamic>{
        'renegotiateNonce': _generateNonce(),
        'lastUpdatedAt': FieldValue.serverTimestamp(),
      });
    } else {
      setManualMicMuted(false);
    }
  }

  /// Person B: Immediately stops only Person B's local microphone stream,
  /// removes its RTP sender, and triggers renegotiation without stopping Person A.
  Future<void> disableListenerMicrophone() async {
    _manualMicMuted = true;
    final pc = _peerConnection;
    if (pc != null && _localSenders.isNotEmpty) {
      for (final sender in List<RTCRtpSender>.from(_localSenders)) {
        try {
          await pc.removeTrack(sender);
        } catch (_) {}
      }
      _localSenders.clear();
      final db = _db;
      final pairId = _activePairId;
      if (db != null && pairId != null) {
        try {
          await db.collection('sessions').doc(pairId).update(<String, dynamic>{
            'renegotiateNonce': _generateNonce(),
            'lastUpdatedAt': FieldValue.serverTimestamp(),
          });
        } catch (_) {}
      }
    }
    _localSenders.clear();
    if (_localStream != null) {
      for (final track in _localStream!.getTracks()) {
        await track.stop();
      }
      await _localStream!.dispose();
      _localStream = null;
    }
  }

  /// Called when iOS/OS reports an audio interruption began (call, Siri, alarm).
  /// Immediately pauses mic capture / playback while preserving manual mute state
  /// and keeping Firebase pairing and signaling intact.
  void handleInterruptionBegan({required bool isTransmitter}) {
    _interruptionPausedMic = true;
    for (final track in _localStream?.getAudioTracks() ?? const []) {
      track.enabled = false;
    }
    for (final track in _remoteStream?.getAudioTracks() ?? const []) {
      track.enabled = false;
    }
    pauseVideoForBackground();
    _updateDiagnostics(
      _diagnostics.copyWith(
        phase: WebRtcConnectionPhase.interrupted,
        audioInterrupted: true,
        lastError: 'Audio interrupted by system or external call.',
      ),
    );
  }

  /// Called when iOS/OS reports an audio interruption ended.
  /// Restores microphone only when [shouldResume] and [sessionReactivated] are true
  /// and the user had not manually muted the mic. Renegotiates WebRTC if needed.
  Future<bool> handleInterruptionEnded({
    required bool shouldResume,
    required bool sessionReactivated,
    required bool isTransmitter,
  }) async {
    if (!shouldResume) {
      _interruptionPausedMic = true;
      _updateDiagnostics(
        _diagnostics.copyWith(
          phase: WebRtcConnectionPhase.interrupted,
          audioInterrupted: true,
          lastError:
              'Audio interruption ended without system resumption permission.',
        ),
      );
      return false;
    }

    if (!sessionReactivated) {
      _interruptionPausedMic = true;
      _updateDiagnostics(
        _diagnostics.copyWith(
          phase: WebRtcConnectionPhase.failed,
          audioInterrupted: true,
          lastError:
              'Unable to reactivate iOS audio session after interruption.',
        ),
      );
      return false;
    }

    _interruptionPausedMic = false;
    if (isTransmitter) {
      final shouldEnableMic = !_manualMicMuted;
      for (final track in _localStream?.getAudioTracks() ?? const []) {
        track.enabled = shouldEnableMic;
      }
    }
    final shouldEnablePlayback = !_localMuted;
    for (final track in _remoteStream?.getAudioTracks() ?? const []) {
      track.enabled = shouldEnablePlayback;
    }
    await _applySpeakerphoneRoute();

    final pc = _peerConnection;
    if (pc == null) {
      _updateDiagnostics(
        _diagnostics.copyWith(
          phase: WebRtcConnectionPhase.disconnected,
          audioInterrupted: false,
          clearError: true,
        ),
      );
      return true;
    }

    final connState = pc.connectionState;
    if (connState != RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
      _updateDiagnostics(
        _diagnostics.copyWith(
          phase: WebRtcConnectionPhase.reconnecting,
          audioInterrupted: false,
          clearError: true,
        ),
      );
      final db = _db;
      if (isTransmitter &&
          _activePairId != null &&
          db != null &&
          !_restartingIce) {
        await _triggerIceRestart(
          pc,
          sessionRef: db.collection('sessions').doc(_activePairId),
        );
      }
      return true;
    }

    final mediaFlowing = await _verifyMediaFlow(pc, isTransmitter: isTransmitter);
    _updateDiagnostics(
      _diagnostics.copyWith(
        phase: mediaFlowing
            ? WebRtcConnectionPhase.connected
            : WebRtcConnectionPhase.reconnecting,
        audioInterrupted: false,
        clearError: true,
      ),
    );
    return true;
  }

  Future<bool> _verifyMediaFlow(
    RTCPeerConnection pc, {
    required bool isTransmitter,
  }) async {
    try {
      final stats = await pc.getStats();
      final targetType = isTransmitter ? 'outbound-rtp' : 'inbound-rtp';
      for (final report in stats) {
        if (report.type == targetType) {
          final bytesKey = isTransmitter ? 'bytesSent' : 'bytesReceived';
          final raw = report.values[bytesKey];
          final bytes = raw is num ? raw.toInt() : int.tryParse('$raw') ?? 0;
          if (bytes > 0) return true;
        }
      }
      // If stats haven't populated yet on an active connected PC, allow Connected.
      return pc.connectionState ==
          RTCPeerConnectionState.RTCPeerConnectionStateConnected;
    } catch (_) {
      return pc.connectionState ==
          RTCPeerConnectionState.RTCPeerConnectionStateConnected;
    }
  }

  @visibleForTesting
  void debugAttachStreams({MediaStream? local, MediaStream? remote}) {
    _localStream = local;
    _remoteStream = remote;
  }

  @visibleForTesting
  static Map<String, dynamic> restartOfferConstraints({
    required bool includeVideo,
  }) {
    return <String, dynamic>{
      'iceRestart': true,
      'offerToReceiveAudio': true,
      'offerToReceiveVideo': includeVideo,
    };
  }

  Future<void> _triggerIceRestart(
    RTCPeerConnection pc, {
    required DocumentReference<Map<String, dynamic>> sessionRef,
  }) async {
    if (_restartingIce) return;
    _restartingIce = true;
    try {
      await pc.restartIce();
      final includeVideo =
          _localCameraEnabled || remoteRenderer.srcObject != null;
      final restartOffer = await pc.createOffer(
        restartOfferConstraints(includeVideo: includeVideo),
      );
      await pc.setLocalDescription(restartOffer);
      await sessionRef.update(<String, dynamic>{
        'status': SessionStatus.reconnecting.name,
        'offer': <String, dynamic>{
          'sdp': restartOffer.sdp,
          'type': restartOffer.type,
        },
        'lastUpdatedAt': FieldValue.serverTimestamp(),
      });
    } catch (_) {
      _updateDiagnostics(
        _diagnostics.copyWith(
          phase: WebRtcConnectionPhase.failed,
          lastError: 'ICE restart failed. Stop and start sharing again.',
        ),
      );
    } finally {
      _restartingIce = false;
    }
  }

  /// Person B: Mutes or unmutes local audio playback without affecting Person A.
  void setLocalPlaybackMuted(bool muted) {
    _localMuted = muted;
    final effectiveEnabled = !muted && !_interruptionPausedMic;
    final tracks = _remoteStream?.getAudioTracks() ?? const [];
    for (final track in tracks) {
      track.enabled = effectiveEnabled;
    }
  }

  /// Person B: Switches between loudspeaker and earpiece when no Bluetooth
  /// headset is active.
  Future<void> setSpeakerphoneOn(bool enabled) async {
    _speakerphoneOn = enabled;
    await _applySpeakerphoneRoute();
  }

  bool get isLocalCameraEnabled => _localCameraEnabled;
  bool get isUsingFrontCamera => _usingFrontCamera;

  Future<void> _ensureVideoRenderers() async {
    if (_renderersInitialized) return;
    await localRenderer.initialize();
    await remoteRenderer.initialize();
    _renderersInitialized = true;
  }

  Future<void> setCameraEnabled(bool enabled) async {
    _localCameraEnabled = enabled;
    final videoTracks = _localStream?.getVideoTracks() ?? const [];
    for (final track in videoTracks) {
      track.enabled = enabled && !_pausedVideoForBackground;
    }
  }

  Future<void> switchCamera() async {
    final videoTracks = _localStream?.getVideoTracks() ?? const [];
    if (videoTracks.isEmpty) return;
    await Helper.switchCamera(videoTracks.first);
    _usingFrontCamera = !_usingFrontCamera;
  }

  void pauseVideoForBackground() {
    if (!_videoCallActive) return;
    _pausedVideoForBackground = true;
    for (final track in _localStream?.getVideoTracks() ?? const []) {
      track.enabled = false;
    }
  }

  void resumeVideoFromBackground() {
    if (!_videoCallActive) return;
    _pausedVideoForBackground = false;
    for (final track in _localStream?.getVideoTracks() ?? const []) {
      track.enabled = _localCameraEnabled;
    }
  }

  Future<void> setAudioOutputRoute(AudioOutputRoute route) async {
    _speakerphoneOn = route == AudioOutputRoute.loudspeaker;
    await _applySpeakerphoneRoute();
  }

  bool get hasActiveLocalAudioTrack =>
      _localStream != null &&
      _localStream!.getAudioTracks().any((t) => t.enabled);

  bool get hasActiveOutgoingSender =>
      _localSenders.isNotEmpty && hasActiveLocalAudioTrack;

  Future<void> _applySpeakerphoneRoute() async {
    try {
      await Helper.setSpeakerphoneOn(_speakerphoneOn);
    } catch (_) {
      // Best-effort on platforms that do not support Helper.setSpeakerphoneOn.
    }
  }

  /// Person A: Immediately stops microphone capture and marks the session stopped.
  Future<void> stopTransmitterSession(
    String? pairId, {
    String? stopReason,
  }) async {
    final db = _db;
    if (db != null && pairId != null) {
      try {
        await db.collection('sessions').doc(pairId).update(<String, dynamic>{
          'status': SessionStatus.stopped.name,
          'listenerConnected': false,
          'stopReason': stopReason,
          'lastUpdatedAt': FieldValue.serverTimestamp(),
        });
      } catch (_) {
        // Still tear down local media immediately even if network is offline.
      }
    }
    await disposeSession();
  }

  /// Person B: Disconnects from the stream cleanly.
  Future<void> disconnectListener(String? pairId) async {
    final db = _db;
    if (db != null && pairId != null) {
      try {
        await db.collection('sessions').doc(pairId).update(<String, dynamic>{
          'listenerConnected': false,
          'lastUpdatedAt': FieldValue.serverTimestamp(),
        });
      } catch (_) {
        // Ignore network errors during local disconnect.
      }
    }
    await disposeSession();
  }

  Future<void> disposeSession() async {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    await _sessionSub?.cancel();
    _sessionSub = null;
    await _iceSub?.cancel();
    _iceSub = null;

    _localSenders.clear();
    if (_localStream != null) {
      for (final track in _localStream!.getTracks()) {
        await track.stop();
      }
      await _localStream!.dispose();
      _localStream = null;
    }

    if (_remoteStream != null) {
      for (final track in _remoteStream!.getTracks()) {
        await track.stop();
      }
      await _remoteStream!.dispose();
      _remoteStream = null;
    }

    if (_peerConnection != null) {
      await _peerConnection!.close();
      await _peerConnection!.dispose();
      _peerConnection = null;
    }

    _remoteDescriptionSet = false;
    _pendingRemoteCandidates.clear();
    _lastHandledOfferSdp = null;
    _activePairId = null;
    _manualMicMuted = false;
    _interruptionPausedMic = false;
    _restartingIce = false;
    _updateDiagnostics(
      ConnectionDiagnostics.initial().copyWith(
        relayOnlyMode: _diagnostics.relayOnlyMode,
        turnServersCount: _turnService.lastDiagnostics.parsedTurnServersCount,
      ),
    );
  }

  void _attachConnectionListeners(
    RTCPeerConnection pc, {
    required DocumentReference<Map<String, dynamic>> sessionRef,
    required String sessionNonce,
    required bool isTransmitter,
  }) {
    pc.onIceConnectionState = (state) async {
      final label = state.name;
      var nextPhase = _diagnostics.phase;
      if (state == RTCIceConnectionState.RTCIceConnectionStateConnected ||
          state == RTCIceConnectionState.RTCIceConnectionStateCompleted) {
        nextPhase = WebRtcConnectionPhase.connected;
        _restartingIce = false;
      } else if (state == RTCIceConnectionState.RTCIceConnectionStateChecking) {
        nextPhase = WebRtcConnectionPhase.connecting;
      } else if (state == RTCIceConnectionState.RTCIceConnectionStateDisconnected) {
        nextPhase = WebRtcConnectionPhase.reconnecting;
      } else if (state == RTCIceConnectionState.RTCIceConnectionStateFailed) {
        nextPhase = isTransmitter
            ? WebRtcConnectionPhase.reconnecting
            : WebRtcConnectionPhase.failed;
      }

      _updateDiagnostics(
        _diagnostics.copyWith(iceState: label, phase: nextPhase),
      );

      if (state == RTCIceConnectionState.RTCIceConnectionStateFailed &&
          isTransmitter &&
          !_restartingIce) {
        await _triggerIceRestart(pc, sessionRef: sessionRef);
      }
    };

    pc.onSignalingState = (state) {
      _updateDiagnostics(_diagnostics.copyWith(signalingState: state.name));
    };

    pc.onConnectionState = (state) async {
      var nextPhase = _diagnostics.phase;
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        nextPhase = WebRtcConnectionPhase.connected;
        _checkRelayUsage(pc);
        if (!isTransmitter) {
          await _applySpeakerphoneRoute();
        }
      } else if (state ==
          RTCPeerConnectionState.RTCPeerConnectionStateConnecting) {
        nextPhase = WebRtcConnectionPhase.connecting;
      } else if (state ==
          RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
        nextPhase = WebRtcConnectionPhase.reconnecting;
      } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        nextPhase = WebRtcConnectionPhase.failed;
        _updateDiagnostics(
          _diagnostics.copyWith(
            peerState: state.name,
            phase: nextPhase,
            lastError:
                'WebRTC peer connection failed. Verify TURN credentials or network connectivity.',
          ),
        );
        return;
      } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
        nextPhase = WebRtcConnectionPhase.disconnected;
      }

      _updateDiagnostics(
        _diagnostics.copyWith(peerState: state.name, phase: nextPhase),
      );
    };
  }

  Future<void> _checkRelayUsage(RTCPeerConnection pc) async {
    try {
      final stats = await pc.getStats();
      var relay = false;
      for (final report in stats) {
        if (report.type == 'local-candidate' ||
            report.type == 'remote-candidate') {
          final candidateType = report.values['candidateType'] as String?;
          if (candidateType == 'relay') {
            relay = true;
            break;
          }
        }
      }
      _updateDiagnostics(_diagnostics.copyWith(usingTurnRelay: relay));
    } catch (_) {
      // Stats inspection is best-effort.
    }
  }

  LiveAudioSession _sessionFromDoc(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data()!;
    final statusName = data['status'] as String? ?? 'idle';
    final status = SessionStatus.values.firstWhere(
      (s) => s.name == statusName,
      orElse: () => SessionStatus.idle,
    );
    return LiveAudioSession(
      sessionId: doc.id,
      pairId: data['pairId'] as String? ?? doc.id,
      transmitterUid: data['transmitterUid'] as String? ?? '',
      listenerUid: data['listenerUid'] as String? ?? '',
      status: status,
      sessionNonce: data['sessionNonce'] as String? ?? '',
      callId: data['callId'] as String?,
      createdAt:
          (data['createdAt'] as Timestamp?)?.toDate() ?? DateTime.now(),
      expiresAt:
          (data['expiresAt'] as Timestamp?)?.toDate() ?? DateTime.now(),
      listenerConnected: data['listenerConnected'] as bool? ?? false,
      stopReason: data['stopReason'] as String?,
      lastUpdatedAt: (data['lastUpdatedAt'] as Timestamp?)?.toDate(),
    );
  }
}
