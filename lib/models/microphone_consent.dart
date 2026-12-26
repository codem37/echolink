/// Persistent standing microphone consent and availability state for a paired user.
class UserMicrophoneConsent {
  const UserMicrophoneConsent({
    required this.uid,
    required this.pairId,
    required this.microphoneConsentEnabled,
    required this.microphoneSystemPermissionGranted,
    required this.microphoneServiceActive,
    required this.microphoneStreamActive,
    this.microphoneLastActiveAt,
    this.microphoneConsentUpdatedAt,
  });

  const UserMicrophoneConsent.initial({
    required this.uid,
    required this.pairId,
  })  : microphoneConsentEnabled = false,
        microphoneSystemPermissionGranted = false,
        microphoneServiceActive = false,
        microphoneStreamActive = false,
        microphoneLastActiveAt = null,
        microphoneConsentUpdatedAt = null;

  final String uid;
  final String pairId;
  final bool microphoneConsentEnabled;
  final bool microphoneSystemPermissionGranted;
  final bool microphoneServiceActive;
  final bool microphoneStreamActive;
  final DateTime? microphoneLastActiveAt;
  final DateTime? microphoneConsentUpdatedAt;

  bool get isReadyForSession =>
      microphoneConsentEnabled && microphoneSystemPermissionGranted;

  UserMicrophoneConsent copyWith({
    bool? microphoneConsentEnabled,
    bool? microphoneSystemPermissionGranted,
    bool? microphoneServiceActive,
    bool? microphoneStreamActive,
    DateTime? microphoneLastActiveAt,
    DateTime? microphoneConsentUpdatedAt,
  }) {
    return UserMicrophoneConsent(
      uid: uid,
      pairId: pairId,
      microphoneConsentEnabled:
          microphoneConsentEnabled ?? this.microphoneConsentEnabled,
      microphoneSystemPermissionGranted: microphoneSystemPermissionGranted ??
          this.microphoneSystemPermissionGranted,
      microphoneServiceActive:
          microphoneServiceActive ?? this.microphoneServiceActive,
      microphoneStreamActive:
          microphoneStreamActive ?? this.microphoneStreamActive,
      microphoneLastActiveAt:
          microphoneLastActiveAt ?? this.microphoneLastActiveAt,
      microphoneConsentUpdatedAt:
          microphoneConsentUpdatedAt ?? this.microphoneConsentUpdatedAt,
    );
  }

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'uid': uid,
      'pairId': pairId,
      'microphoneConsentEnabled': microphoneConsentEnabled,
      'microphoneSystemPermissionGranted': microphoneSystemPermissionGranted,
      'microphoneServiceActive': microphoneServiceActive,
      'microphoneStreamActive': microphoneStreamActive,
      'microphoneLastActiveAt': microphoneLastActiveAt?.toUtc().toIso8601String(),
      'microphoneConsentUpdatedAt':
          microphoneConsentUpdatedAt?.toUtc().toIso8601String(),
    };
  }

  factory UserMicrophoneConsent.fromMap(
    Map<String, dynamic> map, {
    String? fallbackUid,
    String? fallbackPairId,
  }) {
    return UserMicrophoneConsent(
      uid: (map['uid'] as String?) ?? fallbackUid ?? '',
      pairId: (map['pairId'] as String?) ?? fallbackPairId ?? '',
      microphoneConsentEnabled:
          map['microphoneConsentEnabled'] as bool? ?? false,
      microphoneSystemPermissionGranted:
          map['microphoneSystemPermissionGranted'] as bool? ?? false,
      microphoneServiceActive: map['microphoneServiceActive'] as bool? ?? false,
      microphoneStreamActive: map['microphoneStreamActive'] as bool? ?? false,
      microphoneLastActiveAt: _parseTimestamp(map['microphoneLastActiveAt']),
      microphoneConsentUpdatedAt:
          _parseTimestamp(map['microphoneConsentUpdatedAt']),
    );
  }

  static DateTime? _parseTimestamp(dynamic raw) {
    if (raw == null) return null;
    if (raw is DateTime) return raw;
    if (raw is String) return DateTime.tryParse(raw);
    try {
      // Supports Firestore Timestamp without coupling model directly to cloud_firestore.
      final dynamic dt = (raw as dynamic).toDate();
      if (dt is DateTime) return dt;
    } catch (_) {}
    return null;
  }
}

/// Partner-initiated request to start/join a voice session with a consenting owner.
class MicrophoneSessionRequest {
  const MicrophoneSessionRequest({
    required this.requestId,
    required this.pairId,
    required this.requesterUid,
    required this.targetUid,
    required this.status,
    required this.createdAt,
  });

  final String requestId;
  final String pairId;
  final String requesterUid;
  final String targetUid;
  final String status; // 'pending' | 'accepted' | 'rejected' | 'cancelled'
  final DateTime createdAt;

  bool get isPending => status == 'pending';
}
