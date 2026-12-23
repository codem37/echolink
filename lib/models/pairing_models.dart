/// Role in a paired two-person EchoLink connection.
enum PairRole {
  transmitter,
  listener,
}

/// One-time invitation created by Person A (or either user) to pair.
class PairInvite {
  const PairInvite({
    required this.inviteCode,
    required this.creatorUid,
    required this.creatorEmail,
    required this.creatorName,
    required this.creatorRole,
    required this.createdAt,
    required this.expiresAt,
    required this.used,
    this.usedByUid,
    this.pairId,
  });

  final String inviteCode;
  final String creatorUid;
  final String creatorEmail;
  final String creatorName;
  final PairRole creatorRole;
  final DateTime createdAt;
  final DateTime expiresAt;
  final bool used;
  final String? usedByUid;
  final String? pairId;

  bool get isExpired => DateTime.now().isAfter(expiresAt);
  bool get isAcceptable => !used && !isExpired;
}

/// Active two-person pairing record enforcing exactly two authorized UIDs.
class PairConnection {
  const PairConnection({
    required this.pairId,
    required this.memberUids,
    required this.transmitterUid,
    required this.listenerUid,
    required this.transmitterName,
    required this.listenerName,
    required this.status,
    required this.createdAt,
  });

  final String pairId;
  final List<String> memberUids;
  final String transmitterUid;
  final String listenerUid;
  final String transmitterName;
  final String listenerName;
  final String status; // 'active' | 'revoked'
  final DateTime createdAt;

  bool get isActive => status == 'active' && memberUids.length == 2;

  PairRole roleForUid(String uid) =>
      uid == transmitterUid ? PairRole.transmitter : PairRole.listener;

  String partnerNameForUid(String uid) =>
      uid == transmitterUid ? listenerName : transmitterName;

  String partnerUidForUid(String uid) =>
      uid == transmitterUid ? listenerUid : transmitterUid;
}
