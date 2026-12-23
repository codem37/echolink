/// Live WebRTC signaling session state stored in Firestore.
enum SessionStatus {
  idle,
  starting,
  sharing,
  connected,
  reconnecting,
  stopped,
  error,
}

/// Accurate real-time WebRTC peer connection phase shown in the UI.
enum WebRtcConnectionPhase {
  disconnected,
  connecting,
  connected,
  reconnecting,
  interrupted,
  failed,
}

extension WebRtcConnectionPhaseLabel on WebRtcConnectionPhase {
  String get label {
    switch (this) {
      case WebRtcConnectionPhase.disconnected:
        return 'Disconnected';
      case WebRtcConnectionPhase.connecting:
        return 'Connecting';
      case WebRtcConnectionPhase.connected:
        return 'Connected';
      case WebRtcConnectionPhase.reconnecting:
        return 'Reconnecting';
      case WebRtcConnectionPhase.interrupted:
        return 'Audio Interrupted';
      case WebRtcConnectionPhase.failed:
        return 'Failed';
    }
  }
}

class LiveAudioSession {
  const LiveAudioSession({
    required this.sessionId,
    required this.pairId,
    required this.transmitterUid,
    required this.listenerUid,
    required this.status,
    required this.createdAt,
    required this.expiresAt,
    this.sessionNonce = '',
    this.listenerConnected = false,
    this.stopReason,
    this.lastUpdatedAt,
  });

  final String sessionId;
  final String pairId;
  final String transmitterUid;
  final String listenerUid;
  final SessionStatus status;
  final DateTime createdAt;
  final DateTime expiresAt;
  final String sessionNonce;
  final bool listenerConnected;
  final String? stopReason;
  final DateTime? lastUpdatedAt;

  bool get isActive =>
      status == SessionStatus.starting ||
      status == SessionStatus.sharing ||
      status == SessionStatus.connected ||
      status == SessionStatus.reconnecting;
}

/// Real-time diagnostics surfaced on the Connection Status screen.
class ConnectionDiagnostics {
  const ConnectionDiagnostics({
    required this.phase,
    required this.iceState,
    required this.signalingState,
    required this.peerState,
    required this.usingTurnRelay,
    required this.relayOnlyMode,
    required this.turnServersCount,
    required this.bluetoothRouteActive,
    required this.backgroundServiceActive,
    this.audioInterrupted = false,
    this.lastError,
  });

  const ConnectionDiagnostics.initial()
      : phase = WebRtcConnectionPhase.disconnected,
        iceState = 'new',
        signalingState = 'stable',
        peerState = 'disconnected',
        usingTurnRelay = false,
        relayOnlyMode = false,
        turnServersCount = 0,
        bluetoothRouteActive = false,
        backgroundServiceActive = false,
        audioInterrupted = false,
        lastError = null;

  final WebRtcConnectionPhase phase;
  final String iceState;
  final String signalingState;
  final String peerState;
  final bool usingTurnRelay;
  final bool relayOnlyMode;
  final int turnServersCount;
  final bool bluetoothRouteActive;
  final bool backgroundServiceActive;
  final bool audioInterrupted;
  final String? lastError;

  ConnectionDiagnostics copyWith({
    WebRtcConnectionPhase? phase,
    String? iceState,
    String? signalingState,
    String? peerState,
    bool? usingTurnRelay,
    bool? relayOnlyMode,
    int? turnServersCount,
    bool? bluetoothRouteActive,
    bool? backgroundServiceActive,
    bool? audioInterrupted,
    String? lastError,
    bool clearError = false,
  }) {
    return ConnectionDiagnostics(
      phase: phase ?? this.phase,
      iceState: iceState ?? this.iceState,
      signalingState: signalingState ?? this.signalingState,
      peerState: peerState ?? this.peerState,
      usingTurnRelay: usingTurnRelay ?? this.usingTurnRelay,
      relayOnlyMode: relayOnlyMode ?? this.relayOnlyMode,
      turnServersCount: turnServersCount ?? this.turnServersCount,
      bluetoothRouteActive: bluetoothRouteActive ?? this.bluetoothRouteActive,
      backgroundServiceActive:
          backgroundServiceActive ?? this.backgroundServiceActive,
      audioInterrupted: audioInterrupted ?? this.audioInterrupted,
      lastError: clearError ? null : (lastError ?? this.lastError),
    );
  }
}
