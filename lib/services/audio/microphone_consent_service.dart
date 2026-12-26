import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../../models/microphone_consent.dart';

/// Manages persistent bilateral microphone consent and partner session requests.
abstract class MicrophoneConsentService {
  Stream<UserMicrophoneConsent?> watchConsent({
    required String pairId,
    required String uid,
  });

  Stream<List<MicrophoneSessionRequest>> watchPendingRequests({
    required String pairId,
    required String targetUid,
  });

  Future<void> upsertConsent(UserMicrophoneConsent consent);

  Future<void> requestSession({
    required String pairId,
    required String requesterUid,
    required String targetUid,
  });

  Future<void> updateRequestStatus({
    required String pairId,
    required String requestId,
    required String status,
  });
}

class FirestoreMicrophoneConsentService implements MicrophoneConsentService {
  FirestoreMicrophoneConsentService({FirebaseFirestore? firestore})
      : _injectedDb = firestore;

  final FirebaseFirestore? _injectedDb;
  FirebaseFirestore get _db => _injectedDb ?? FirebaseFirestore.instance;

  @override
  Stream<UserMicrophoneConsent?> watchConsent({
    required String pairId,
    required String uid,
  }) {
    return _db
        .collection('pairs')
        .doc(pairId)
        .collection('micConsent')
        .doc(uid)
        .snapshots()
        .map((snap) {
      final data = snap.data();
      if (data == null) return null;
      return UserMicrophoneConsent.fromMap(
        data,
        fallbackUid: uid,
        fallbackPairId: pairId,
      );
    });
  }

  @override
  Stream<List<MicrophoneSessionRequest>> watchPendingRequests({
    required String pairId,
    required String targetUid,
  }) {
    return _db
        .collection('pairs')
        .doc(pairId)
        .collection('micRequests')
        .where('targetUid', isEqualTo: targetUid)
        .where('status', isEqualTo: 'pending')
        .snapshots()
        .map((snap) {
      return snap.docs.map((doc) {
        final d = doc.data();
        final ts = d['createdAt'];
        final createdAt = ts is Timestamp ? ts.toDate() : DateTime.now();
        return MicrophoneSessionRequest(
          requestId: doc.id,
          pairId: pairId,
          requesterUid: d['requesterUid'] as String? ?? '',
          targetUid: d['targetUid'] as String? ?? targetUid,
          status: d['status'] as String? ?? 'pending',
          createdAt: createdAt,
        );
      }).toList();
    });
  }

  @override
  Future<void> upsertConsent(UserMicrophoneConsent consent) async {
    final path = 'pairs/${consent.pairId}/micConsent/${consent.uid}';
    debugPrint(
      '[EchoLink Firestore] op=upsert path=$path uid=${consent.uid} '
      'pairId=${consent.pairId}',
    );
    try {
      await _db
          .collection('pairs')
          .doc(consent.pairId)
          .collection('micConsent')
          .doc(consent.uid)
          .set(<String, dynamic>{
        'uid': consent.uid,
        'pairId': consent.pairId,
        'microphoneConsentEnabled': consent.microphoneConsentEnabled,
        'microphoneSystemPermissionGranted':
            consent.microphoneSystemPermissionGranted,
        'microphoneServiceActive': consent.microphoneServiceActive,
        'microphoneStreamActive': consent.microphoneStreamActive,
        'microphoneLastActiveAt': consent.microphoneLastActiveAt == null
            ? null
            : Timestamp.fromDate(consent.microphoneLastActiveAt!),
        'microphoneConsentUpdatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } on FirebaseException catch (e) {
      debugPrint(
        '[EchoLink Firestore] DENIED op=upsert path=$path '
        'uid=${consent.uid} code=${e.code} message=${e.message}',
      );
      rethrow;
    }
  }

  @override
  Future<void> requestSession({
    required String pairId,
    required String requesterUid,
    required String targetUid,
  }) async {
    final path = 'pairs/$pairId/micRequests';
    debugPrint(
      '[EchoLink Firestore] op=create path=$path pairId=$pairId '
      'requesterUid=$requesterUid targetUid=$targetUid',
    );
    // Firestore Security Rules verify targetUid's microphoneConsentEnabled == true.
    try {
      await _db
          .collection('pairs')
          .doc(pairId)
          .collection('micRequests')
          .add(<String, dynamic>{
        'pairId': pairId,
        'requesterUid': requesterUid,
        'targetUid': targetUid,
        'status': 'pending',
        'createdAt': FieldValue.serverTimestamp(),
      });
    } on FirebaseException catch (e) {
      debugPrint(
        '[EchoLink Firestore] DENIED op=create path=$path '
        'requesterUid=$requesterUid targetUid=$targetUid '
        'code=${e.code} message=${e.message}',
      );
      rethrow;
    }
  }

  @override
  Future<void> updateRequestStatus({
    required String pairId,
    required String requestId,
    required String status,
  }) async {
    await _db
        .collection('pairs')
        .doc(pairId)
        .collection('micRequests')
        .doc(requestId)
        .update(<String, dynamic>{
      'status': status,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }
}

/// In-memory fallback for Local Preview mode and unit tests without Firebase.
class LocalMicrophoneConsentService implements MicrophoneConsentService {
  final Map<String, UserMicrophoneConsent> _consents = {};
  final Map<String, List<MicrophoneSessionRequest>> _requests = {};
  final StreamController<void> _changes = StreamController<void>.broadcast();

  String _key(String pairId, String uid) => '$pairId::$uid';

  @override
  Stream<UserMicrophoneConsent?> watchConsent({
    required String pairId,
    required String uid,
  }) async* {
    yield _consents[_key(pairId, uid)];
    await for (final _ in _changes.stream) {
      yield _consents[_key(pairId, uid)];
    }
  }

  @override
  Stream<List<MicrophoneSessionRequest>> watchPendingRequests({
    required String pairId,
    required String targetUid,
  }) async* {
    List<MicrophoneSessionRequest> current() => (_requests[pairId] ?? const [])
        .where((r) => r.targetUid == targetUid && r.isPending)
        .toList();

    yield current();
    await for (final _ in _changes.stream) {
      yield current();
    }
  }

  @override
  Future<void> upsertConsent(UserMicrophoneConsent consent) async {
    _consents[_key(consent.pairId, consent.uid)] = consent.copyWith(
      microphoneConsentUpdatedAt:
          consent.microphoneConsentUpdatedAt ?? DateTime.now(),
    );
    _changes.add(null);
  }

  @override
  Future<void> requestSession({
    required String pairId,
    required String requesterUid,
    required String targetUid,
  }) async {
    final targetConsent = _consents[_key(pairId, targetUid)];
    if (targetConsent == null || !targetConsent.microphoneConsentEnabled) {
      throw StateError(
        'Partner has not enabled standing microphone consent.',
      );
    }
    final list = _requests.putIfAbsent(pairId, () => []);
    list.add(
      MicrophoneSessionRequest(
        requestId: 'req_${list.length + 1}',
        pairId: pairId,
        requesterUid: requesterUid,
        targetUid: targetUid,
        status: 'pending',
        createdAt: DateTime.now(),
      ),
    );
    _changes.add(null);
  }

  @override
  Future<void> updateRequestStatus({
    required String pairId,
    required String requestId,
    required String status,
  }) async {
    final list = _requests[pairId];
    if (list == null) return;
    for (var i = 0; i < list.length; i++) {
      if (list[i].requestId == requestId) {
        final r = list[i];
        list[i] = MicrophoneSessionRequest(
          requestId: r.requestId,
          pairId: r.pairId,
          requesterUid: r.requesterUid,
          targetUid: r.targetUid,
          status: status,
          createdAt: r.createdAt,
        );
      }
    }
    _changes.add(null);
  }
}
