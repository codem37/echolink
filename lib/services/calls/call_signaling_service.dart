import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../../models/session_models.dart';

/// Manages paired voice & video call invitations and call state transitions.
abstract class CallSignalingService {
  Stream<CallSessionRecord?> watchCurrentCall(String pairId);

  Future<CallSessionRecord> startCall({
    required String pairId,
    required String callerUid,
    required String calleeUid,
    required EchoCallType callType,
  });

  Future<void> updateCallState({
    required String pairId,
    required EchoCallState callState,
    bool markConnected = false,
  });
}

class FirestoreCallSignalingService implements CallSignalingService {
  FirestoreCallSignalingService({FirebaseFirestore? firestore})
      : _injectedDb = firestore;

  final FirebaseFirestore? _injectedDb;
  FirebaseFirestore get _db => _injectedDb ?? FirebaseFirestore.instance;

  DocumentReference<Map<String, dynamic>> _callDoc(String pairId) =>
      _db.collection('pairs').doc(pairId).collection('calls').doc('current');

  @override
  Stream<CallSessionRecord?> watchCurrentCall(String pairId) {
    return _callDoc(pairId).snapshots().map((snap) {
      final d = snap.data();
      if (d == null) return null;
      final typeStr = d['callType'] as String? ?? 'voice';
      final stateStr = d['callState'] as String? ?? 'idle';
      final createdTs = d['createdAt'];
      final connectedTs = d['connectedAt'];
      return CallSessionRecord(
        callId: d['callId'] as String? ?? 'current',
        pairId: d['pairId'] as String? ?? pairId,
        callerUid: d['callerUid'] as String? ?? '',
        calleeUid: d['calleeUid'] as String? ?? '',
        callType: EchoCallType.values.firstWhere(
          (e) => e.name == typeStr,
          orElse: () => EchoCallType.voice,
        ),
        callState: EchoCallState.values.firstWhere(
          (e) => e.name == stateStr,
          orElse: () => EchoCallState.idle,
        ),
        createdAt:
            createdTs is Timestamp ? createdTs.toDate() : DateTime.now(),
        connectedAt: connectedTs is Timestamp ? connectedTs.toDate() : null,
      );
    });
  }

  @override
  Future<CallSessionRecord> startCall({
    required String pairId,
    required String callerUid,
    required String calleeUid,
    required EchoCallType callType,
  }) async {
    final now = DateTime.now();
    final callId = 'call_${now.microsecondsSinceEpoch}';
    final docRef = _callDoc(pairId);
    await _db.runTransaction<void>((tx) async {
      final existing = await tx.get(docRef);
      if (existing.exists && existing.data() != null) {
        final stateStr = existing.data()!['callState'] as String? ?? 'idle';
        final state = EchoCallState.values.firstWhere(
          (e) => e.name == stateStr,
          orElse: () => EchoCallState.idle,
        );
        if (state.isActive) {
          final updatedAt =
              (existing.data()!['updatedAt'] as Timestamp?)?.toDate() ??
                  (existing.data()!['createdAt'] as Timestamp?)?.toDate();
          final maxStale = (state == EchoCallState.ringing ||
                  state == EchoCallState.outgoing ||
                  state == EchoCallState.incoming ||
                  state == EchoCallState.connecting)
              ? const Duration(seconds: 90)
              : const Duration(minutes: 3);
          final isStale =
              updatedAt != null && now.difference(updatedAt) > maxStale;
          if (!isStale) {
            throw StateError('A call is already in progress.');
          }
        }
      }
      tx.set(docRef, <String, dynamic>{
        'callId': callId,
        'pairId': pairId,
        'callerUid': callerUid,
        'calleeUid': calleeUid,
        'callType': callType.name,
        'callState': EchoCallState.ringing.name,
        'createdAt': FieldValue.serverTimestamp(),
        'connectedAt': null,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    });
    return CallSessionRecord(
      callId: callId,
      pairId: pairId,
      callerUid: callerUid,
      calleeUid: calleeUid,
      callType: callType,
      callState: EchoCallState.ringing,
      createdAt: now,
    );
  }

  @override
  Future<void> updateCallState({
    required String pairId,
    required EchoCallState callState,
    bool markConnected = false,
  }) async {
    await _callDoc(pairId).update(<String, dynamic>{
      'callState': callState.name,
      if (markConnected) 'connectedAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }
}

/// In-memory call signaling for Local Preview and unit tests.
class LocalCallSignalingService implements CallSignalingService {
  final Map<String, CallSessionRecord> _calls = {};
  final StreamController<void> _changes = StreamController<void>.broadcast();

  @override
  Stream<CallSessionRecord?> watchCurrentCall(String pairId) async* {
    yield _calls[pairId];
    await for (final _ in _changes.stream) {
      yield _calls[pairId];
    }
  }

  @override
  Future<CallSessionRecord> startCall({
    required String pairId,
    required String callerUid,
    required String calleeUid,
    required EchoCallType callType,
  }) async {
    final now = DateTime.now();
    final rec = CallSessionRecord(
      callId: 'call_${now.microsecondsSinceEpoch}',
      pairId: pairId,
      callerUid: callerUid,
      calleeUid: calleeUid,
      callType: callType,
      callState: EchoCallState.ringing,
      createdAt: now,
    );
    _calls[pairId] = rec;
    _changes.add(null);
    return rec;
  }

  @override
  Future<void> updateCallState({
    required String pairId,
    required EchoCallState callState,
    bool markConnected = false,
  }) async {
    final existing = _calls[pairId];
    if (existing == null) return;
    _calls[pairId] = CallSessionRecord(
      callId: existing.callId,
      pairId: existing.pairId,
      callerUid: existing.callerUid,
      calleeUid: existing.calleeUid,
      callType: existing.callType,
      callState: callState,
      createdAt: existing.createdAt,
      connectedAt: markConnected ? DateTime.now() : existing.connectedAt,
    );
    _changes.add(null);
  }
}
