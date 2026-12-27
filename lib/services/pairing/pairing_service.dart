import 'dart:async';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../../core/config/app_config.dart';
import '../../models/app_user.dart';
import '../../models/pairing_models.dart';

/// Two-person pairing contract enforcing one-time, expiring invites and
/// strict two-member connections.
abstract class PairingService {
  Stream<PairConnection?> watchActivePair(String uid);
  Future<PairInvite> createInvite({
    required AppUser creator,
    required PairRole creatorRole,
  });
  Future<PairInvite?> fetchInvite(String inviteCode);
  Future<PairConnection> acceptInvite({
    required String inviteCode,
    required AppUser accepter,
  });
  Future<void> unpair(String pairId);
  Future<void> markLocationHistoryDeleted({
    required String pairId,
    required String deletedByUid,
  });
  Stream<DateTime?> watchLocationHistoryDeletedAt(String pairId);
}

class FirestorePairingService implements PairingService {
  FirestorePairingService({FirebaseFirestore? firestore})
      : _db = firestore ?? FirebaseFirestore.instance;

  final FirebaseFirestore _db;

  static const _alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

  String _generateCode() {
    final rng = Random.secure();
    return List.generate(
      AppConfig.inviteCodeLength,
      (_) => _alphabet[rng.nextInt(_alphabet.length)],
    ).join();
  }

  @override
  Stream<PairConnection?> watchActivePair(String uid) {
    return _db
        .collection('pairs')
        .where('memberUids', arrayContains: uid)
        .snapshots()
        .map((snap) {
      for (final doc in snap.docs) {
        final pair = _pairFromDoc(doc);
        if (pair.isActive) return pair;
      }
      return null;
    });
  }

  @override
  Future<PairInvite> createInvite({
    required AppUser creator,
    required PairRole creatorRole,
  }) async {
    final existing = await _db
        .collection('pairs')
        .where('memberUids', arrayContains: creator.uid)
        .get();
    if (existing.docs.any((d) => d.data()['status'] == 'active')) {
      throw StateError(
        'You already have an active connection. Unpair before creating a new invite.',
      );
    }

    final code = _generateCode();
    final now = DateTime.now();
    final expiresAt = now.add(AppConfig.inviteLifetime);

    await _db.collection('pairInvites').doc(code).set({
      'inviteCode': code,
      'creatorUid': creator.uid,
      'creatorEmail': creator.email,
      'creatorName': creator.displayName,
      'creatorRole': creatorRole.name,
      'createdAt': Timestamp.fromDate(now),
      'expiresAt': Timestamp.fromDate(expiresAt),
      'used': false,
      'usedByUid': null,
      'pairId': null,
    });

    return PairInvite(
      inviteCode: code,
      creatorUid: creator.uid,
      creatorEmail: creator.email,
      creatorName: creator.displayName,
      creatorRole: creatorRole,
      createdAt: now,
      expiresAt: expiresAt,
      used: false,
    );
  }

  @override
  Future<PairInvite?> fetchInvite(String inviteCode) async {
    final normalized = inviteCode.trim().toUpperCase();
    if (normalized.isEmpty) return null;
    final doc = await _db.collection('pairInvites').doc(normalized).get();
    if (!doc.exists || doc.data() == null) return null;
    return _inviteFromData(doc.id, doc.data()!);
  }

  @override
  Future<PairConnection> acceptInvite({
    required String inviteCode,
    required AppUser accepter,
  }) async {
    final normalized = inviteCode.trim().toUpperCase();
    final inviteRef = _db.collection('pairInvites').doc(normalized);
    final pairRef = _db.collection('pairs').doc();

    // Verify accepter (and creator for legacy pairs without userActivePairs) are not already paired.
    final existing = await _db
        .collection('pairs')
        .where('memberUids', arrayContains: accepter.uid)
        .get();
    if (existing.docs.any((d) => d.data()['status'] == 'active')) {
      throw StateError(
        'Your account is already paired. Unpair first before accepting a new invitation.',
      );
    }
    final preInvite = await inviteRef.get();
    final preCreatorUid = preInvite.data()?['creatorUid'] as String?;
    if (preCreatorUid != null && preCreatorUid.isNotEmpty) {
      final creatorExisting = await _db
          .collection('pairs')
          .where('memberUids', arrayContains: preCreatorUid)
          .get();
      if (creatorExisting.docs.any((d) => d.data()['status'] == 'active')) {
        throw StateError(
          'The invitation creator is already paired with someone else.',
        );
      }
    }

    return _db.runTransaction<PairConnection>((tx) async {
      final inviteSnap = await tx.get(inviteRef);
      if (!inviteSnap.exists || inviteSnap.data() == null) {
        throw StateError('Invitation code not found.');
      }

      final invite = _inviteFromData(inviteSnap.id, inviteSnap.data()!);
      if (invite.creatorUid == accepter.uid) {
        throw StateError('You cannot accept your own invitation.');
      }
      if (invite.used) {
        throw StateError('This invitation has already been used.');
      }
      if (invite.isExpired) {
        throw StateError('This invitation has expired.');
      }

      final isCreatorTransmitter =
          invite.creatorRole == PairRole.transmitter;
      final transmitterUid =
          isCreatorTransmitter ? invite.creatorUid : accepter.uid;
      final listenerUid =
          isCreatorTransmitter ? accepter.uid : invite.creatorUid;
      final transmitterName =
          isCreatorTransmitter ? invite.creatorName : accepter.displayName;
      final listenerName =
          isCreatorTransmitter ? accepter.displayName : invite.creatorName;
      final now = DateTime.now();

      final creatorLockRef =
          _db.collection('userActivePairs').doc(invite.creatorUid);
      final accepterLockRef =
          _db.collection('userActivePairs').doc(accepter.uid);
      final creatorLock = await tx.get(creatorLockRef);
      if (creatorLock.exists) {
        final lockPairId = creatorLock.data()?['pairId'] as String?;
        if (lockPairId != null && lockPairId.isNotEmpty) {
          final lockPair = await tx.get(_db.collection('pairs').doc(lockPairId));
          if (lockPair.data()?['status'] == 'active') {
            throw StateError(
              'The invitation creator is already paired with someone else.',
            );
          }
        }
      }
      final accepterLock = await tx.get(accepterLockRef);
      if (accepterLock.exists) {
        final lockPairId = accepterLock.data()?['pairId'] as String?;
        if (lockPairId != null && lockPairId.isNotEmpty) {
          final lockPair = await tx.get(_db.collection('pairs').doc(lockPairId));
          if (lockPair.data()?['status'] == 'active') {
            throw StateError(
              'Your account is already paired. Unpair first before accepting a new invitation.',
            );
          }
        }
      }

      tx.update(inviteRef, {
        'used': true,
        'usedByUid': accepter.uid,
        'pairId': pairRef.id,
        'acceptedAt': Timestamp.fromDate(now),
      });

      tx.set(pairRef, {
        'pairId': pairRef.id,
        'memberUids': [transmitterUid, listenerUid],
        'transmitterUid': transmitterUid,
        'listenerUid': listenerUid,
        'transmitterName': transmitterName,
        'listenerName': listenerName,
        'status': 'active',
        'inviteCode': normalized,
        'createdAt': Timestamp.fromDate(now),
      });

      tx.set(creatorLockRef, {'pairId': pairRef.id});
      tx.set(accepterLockRef, {'pairId': pairRef.id});

      return PairConnection(
        pairId: pairRef.id,
        memberUids: [transmitterUid, listenerUid],
        transmitterUid: transmitterUid,
        listenerUid: listenerUid,
        transmitterName: transmitterName,
        listenerName: listenerName,
        status: 'active',
        createdAt: now,
      );
    });
  }

  @override
  Future<void> unpair(String pairId) async {
    final pairRef = _db.collection('pairs').doc(pairId);
    await _db.runTransaction<void>((tx) async {
      final snap = await tx.get(pairRef);
      final data = snap.data();
      tx.update(pairRef, {
        'status': 'revoked',
        'revokedAt': FieldValue.serverTimestamp(),
      });
      if (data != null) {
        final members = List<String>.from(data['memberUids'] as List? ?? const []);
        for (final uid in members) {
          tx.delete(_db.collection('userActivePairs').doc(uid));
        }
      }
    });
  }

  @override
  Future<void> markLocationHistoryDeleted({
    required String pairId,
    required String deletedByUid,
  }) async {
    await _db
        .collection('pairs')
        .doc(pairId)
        .collection('locationControl')
        .doc('state')
        .set(<String, dynamic>{
      'deletedAt': FieldValue.serverTimestamp(),
      'deletedByUid': deletedByUid,
    });
  }

  @override
  Stream<DateTime?> watchLocationHistoryDeletedAt(String pairId) {
    return _db
        .collection('pairs')
        .doc(pairId)
        .collection('locationControl')
        .doc('state')
        .snapshots()
        .map((snap) => (snap.data()?['deletedAt'] as Timestamp?)?.toDate());
  }

  PairInvite _inviteFromData(String code, Map<String, dynamic> data) {
    final roleStr = data['creatorRole'] as String? ?? 'transmitter';
    return PairInvite(
      inviteCode: code,
      creatorUid: data['creatorUid'] as String? ?? '',
      creatorEmail: data['creatorEmail'] as String? ?? '',
      creatorName: data['creatorName'] as String? ?? 'Partner',
      creatorRole:
          roleStr == 'listener' ? PairRole.listener : PairRole.transmitter,
      createdAt:
          (data['createdAt'] as Timestamp?)?.toDate() ?? DateTime.now(),
      expiresAt:
          (data['expiresAt'] as Timestamp?)?.toDate() ?? DateTime.now(),
      used: data['used'] as bool? ?? false,
      usedByUid: data['usedByUid'] as String?,
      pairId: data['pairId'] as String?,
    );
  }

  PairConnection _pairFromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data()!;
    return PairConnection(
      pairId: doc.id,
      memberUids: List<String>.from(data['memberUids'] as List? ?? const []),
      transmitterUid: data['transmitterUid'] as String? ?? '',
      listenerUid: data['listenerUid'] as String? ?? '',
      transmitterName: data['transmitterName'] as String? ?? 'Person A',
      listenerName: data['listenerName'] as String? ?? 'Person B',
      status: data['status'] as String? ?? 'revoked',
      createdAt:
          (data['createdAt'] as Timestamp?)?.toDate() ?? DateTime.now(),
    );
  }
}

/// Local preview pairing service used when Firebase is not configured.
class LocalPreviewPairingService implements PairingService {
  final _controller = StreamController<PairConnection?>.broadcast();
  PairConnection? _activePair;
  final Map<String, PairInvite> _invites = {};

  @override
  Stream<PairConnection?> watchActivePair(String uid) => _controller.stream;

  @override
  Future<PairInvite> createInvite({
    required AppUser creator,
    required PairRole creatorRole,
  }) async {
    const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final rng = Random.secure();
    final code = List.generate(
      AppConfig.inviteCodeLength,
      (_) => alphabet[rng.nextInt(alphabet.length)],
    ).join();
    final now = DateTime.now();
    final invite = PairInvite(
      inviteCode: code,
      creatorUid: creator.uid,
      creatorEmail: creator.email,
      creatorName: creator.displayName,
      creatorRole: creatorRole,
      createdAt: now,
      expiresAt: now.add(AppConfig.inviteLifetime),
      used: false,
    );
    _invites[code] = invite;
    return invite;
  }

  @override
  Future<PairInvite?> fetchInvite(String inviteCode) async {
    return _invites[inviteCode.trim().toUpperCase()];
  }

  @override
  Future<PairConnection> acceptInvite({
    required String inviteCode,
    required AppUser accepter,
  }) async {
    final normalized = inviteCode.trim().toUpperCase();
    final invite = _invites[normalized];
    if (invite == null) {
      throw StateError(
        'Invitation not found in Local Preview. Generate an invite first or configure Firebase for cross-device pairing.',
      );
    }
    _activePair = PairConnection(
      pairId: 'preview-pair-$normalized',
      memberUids: [invite.creatorUid, accepter.uid],
      transmitterUid: invite.creatorRole == PairRole.transmitter
          ? invite.creatorUid
          : accepter.uid,
      listenerUid: invite.creatorRole == PairRole.transmitter
          ? accepter.uid
          : invite.creatorUid,
      transmitterName: invite.creatorRole == PairRole.transmitter
          ? invite.creatorName
          : accepter.displayName,
      listenerName: invite.creatorRole == PairRole.transmitter
          ? accepter.displayName
          : invite.creatorName,
      status: 'active',
      createdAt: DateTime.now(),
    );
    _controller.add(_activePair);
    return _activePair!;
  }

  /// Convenience method for Local Preview UI inspection.
  void setPreviewPair(PairConnection? pair) {
    _activePair = pair;
    _controller.add(pair);
  }

  @override
  Future<void> unpair(String pairId) async {
    _activePair = null;
    _controller.add(null);
  }

  @override
  Future<void> markLocationHistoryDeleted({
    required String pairId,
    required String deletedByUid,
  }) async {}

  @override
  Stream<DateTime?> watchLocationHistoryDeletedAt(String pairId) =>
      const Stream<DateTime?>.empty();
}
