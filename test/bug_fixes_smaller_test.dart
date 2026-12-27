import 'package:flutter_test/flutter_test.dart';

import 'package:echolink/models/session_models.dart';

void main() {
  test('Bug 15: LiveAudioSession expires when heartbeat lastUpdatedAt is > 3 minutes old',
      () {
    final now = DateTime.now();
    final stale = LiveAudioSession(
      sessionId: 'pair-1',
      pairId: 'pair-1',
      transmitterUid: 'uid-a',
      listenerUid: 'uid-b',
      status: SessionStatus.sharing,
      createdAt: now.subtract(const Duration(minutes: 10)),
      expiresAt: now.add(const Duration(hours: 1)),
      lastUpdatedAt: now.subtract(const Duration(minutes: 4)),
    );
    expect(stale.isActive, isFalse);

    final fresh = LiveAudioSession(
      sessionId: 'pair-1',
      pairId: 'pair-1',
      transmitterUid: 'uid-a',
      listenerUid: 'uid-b',
      status: SessionStatus.sharing,
      createdAt: now.subtract(const Duration(minutes: 10)),
      expiresAt: now.add(const Duration(minutes: 2)),
      lastUpdatedAt: now.subtract(const Duration(seconds: 30)),
    );
    expect(fresh.isActive, isTrue);
  });
}
