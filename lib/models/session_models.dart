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

/// Supported EchoLink call media modes.
enum EchoCallType {
  voice,
  video,
}

/// Complete lifecycle states for a voice or video call.
enum EchoCallState {
  idle,
  outgoing,
  incoming,
  ringing,
  connecting,
  connected,
  held,
  reconnecting,
  busy,
  rejected,
  missed,
  ended,
  failed,
}

/// Mutually exclusive audio output routes during a call.
enum AudioOutputRoute {
  earpiece,
  loudspeaker,
  bluetooth,
}

extension EchoCallStateLabel on EchoCallState {
  String get label {
    switch (this) {
      case EchoCallState.idle:
        return 'Idle';
      case EchoCallState.outgoing:
        return 'Calling...';
      case EchoCallState.incoming:
        return 'Incoming Call';
      case EchoCallState.ringing:
        return 'Ringing...';
      case EchoCallState.connecting:
        return 'Connecting...';
      case EchoCallState.connected:
        return 'Connected';
      case EchoCallState.held:
        return 'On Hold (External Call)';
      case EchoCallState.reconnecting:
        return 'Reconnecting...';
      case EchoCallState.busy:
        return 'Partner Busy (In Another Call)';
      case EchoCallState.rejected:
        return 'Call Rejected';
      case EchoCallState.missed:
        return 'Missed Call';
      case EchoCallState.ended:
        return 'Call Ended';
      case EchoCallState.failed:
        return 'Call Failed';
    }
  }

  bool get isActive =>
      this == EchoCallState.outgoing ||
      this == EchoCallState.incoming ||
      this == EchoCallState.ringing ||
      this == EchoCallState.connecting ||
      this == EchoCallState.connected ||
      this == EchoCallState.held ||
      this == EchoCallState.reconnecting;
}

/// Paired voice/video call invitation & state document.
class CallSessionRecord {
  const CallSessionRecord({
    required this.callId,
    required this.pairId,
    required this.callerUid,
    required this.calleeUid,
    required this.callType,
    required this.callState,
    required this.createdAt,
    this.connectedAt,
  });

  final String callId;
  final String pairId;
  final String callerUid;
  final String calleeUid;
  final EchoCallType callType;
  final EchoCallState callState;
  final DateTime createdAt;
  final DateTime? connectedAt;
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
    this.callId,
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
  final String? callId;
  final bool listenerConnected;
  final String? stopReason;
  final DateTime? lastUpdatedAt;

  bool get isActive =>
      !DateTime.now().isAfter(expiresAt) &&
      !(lastUpdatedAt != null &&
          DateTime.now().difference(lastUpdatedAt!) >
              const Duration(minutes: 3)) &&
      (status == SessionStatus.starting ||
          status == SessionStatus.sharing ||
          status == SessionStatus.connected ||
          status == SessionStatus.reconnecting);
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
