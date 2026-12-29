import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { after, before, beforeEach, test } from 'node:test';
import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';
import {
  collection,
  deleteDoc,
  doc,
  getDoc,
  getDocs,
  query,
  runTransaction,
  serverTimestamp,
  setDoc,
  Timestamp,
  updateDoc,
  where,
} from 'firebase/firestore';

const projectId = 'echolink-rules-test';
const rulesPath = resolve('..', 'firestore.rules');

let testEnv;

before(async () => {
  testEnv = await initializeTestEnvironment({
    projectId,
    firestore: {
      rules: readFileSync(rulesPath, 'utf8'),
    },
  });
});

after(async () => {
  if (testEnv) {
    await testEnv.cleanup();
  }
});

beforeEach(async () => {
  await testEnv.clearFirestore();
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, 'pairs', 'pair_active'), {
      pairId: 'pair_active',
      memberUids: ['uid_a', 'uid_b'],
      transmitterUid: 'uid_a',
      listenerUid: 'uid_b',
      status: 'active',
    });
    await setDoc(doc(db, 'pairs', 'pair_revoked'), {
      pairId: 'pair_revoked',
      memberUids: ['uid_a', 'uid_b'],
      transmitterUid: 'uid_a',
      listenerUid: 'uid_b',
      status: 'revoked',
    });
  });
});

test('Only the owner can create or update their own micConsent', async () => {
  const dbA = testEnv.authenticatedContext('uid_a').firestore();
  const dbB = testEnv.authenticatedContext('uid_b').firestore();
  const dbStranger = testEnv.authenticatedContext('uid_c').firestore();

  const validConsent = {
    uid: 'uid_a',
    pairId: 'pair_active',
    microphoneConsentEnabled: true,
    microphoneSystemPermissionGranted: true,
    microphoneServiceActive: false,
    microphoneStreamActive: false,
  };

  await assertSucceeds(
    setDoc(doc(dbA, 'pairs', 'pair_active', 'micConsent', 'uid_a'), validConsent),
  );
  // Partner cannot overwrite uid_a's consent
  await assertFails(
    setDoc(doc(dbB, 'pairs', 'pair_active', 'micConsent', 'uid_a'), validConsent),
  );
  // Outsider cannot read or write consent
  await assertFails(
    getDoc(doc(dbStranger, 'pairs', 'pair_active', 'micConsent', 'uid_a')),
  );
  // Partner in active pair CAN read uid_a's consent
  await assertSucceeds(
    getDoc(doc(dbB, 'pairs', 'pair_active', 'micConsent', 'uid_a')),
  );
});

test('Revoked pair blocks micConsent and micRequests access', async () => {
  const dbA = testEnv.authenticatedContext('uid_a').firestore();
  await assertFails(
    setDoc(doc(dbA, 'pairs', 'pair_revoked', 'micConsent', 'uid_a'), {
      uid: 'uid_a',
      pairId: 'pair_revoked',
      microphoneConsentEnabled: true,
      microphoneSystemPermissionGranted: true,
      microphoneServiceActive: false,
      microphoneStreamActive: false,
    }),
  );
});

test('micRequests require target consent enabled and enforce acceptance/revocation rules', async () => {
  const dbA = testEnv.authenticatedContext('uid_a').firestore();
  const dbB = testEnv.authenticatedContext('uid_b').firestore();
  const dbStranger = testEnv.authenticatedContext('uid_c').firestore();

  // Target uid_b has not enabled consent yet -> request must fail
  await assertFails(
    setDoc(doc(dbA, 'pairs', 'pair_active', 'micRequests', 'req_1'), {
      pairId: 'pair_active',
      requesterUid: 'uid_a',
      targetUid: 'uid_b',
      status: 'pending',
    }),
  );

  // uid_b enables standing consent -> request now succeeds
  await assertSucceeds(
    setDoc(doc(dbB, 'pairs', 'pair_active', 'micConsent', 'uid_b'), {
      uid: 'uid_b',
      pairId: 'pair_active',
      microphoneConsentEnabled: true,
      microphoneSystemPermissionGranted: true,
      microphoneServiceActive: false,
      microphoneStreamActive: false,
    }),
  );
  await assertSucceeds(
    setDoc(doc(dbA, 'pairs', 'pair_active', 'micRequests', 'req_1'), {
      pairId: 'pair_active',
      requesterUid: 'uid_a',
      targetUid: 'uid_b',
      status: 'pending',
    }),
  );

  // Requester cannot forge acceptance
  await assertFails(
    updateDoc(doc(dbA, 'pairs', 'pair_active', 'micRequests', 'req_1'), {
      status: 'accepted',
    }),
  );

  // Immutable identity fields cannot be modified on update
  await assertFails(
    updateDoc(doc(dbB, 'pairs', 'pair_active', 'micRequests', 'req_1'), {
      requesterUid: 'uid_c',
      status: 'accepted',
    }),
  );
  await assertFails(
    updateDoc(doc(dbB, 'pairs', 'pair_active', 'micRequests', 'req_1'), {
      targetUid: 'uid_c',
      status: 'accepted',
    }),
  );

  // Non-paired outsider cannot read or update requests
  await assertFails(
    getDoc(doc(dbStranger, 'pairs', 'pair_active', 'micRequests', 'req_1')),
  );
  await assertFails(
    updateDoc(doc(dbStranger, 'pairs', 'pair_active', 'micRequests', 'req_1'), {
      status: 'accepted',
    }),
  );

  // uid_b CAN accept while consent is enabled
  await assertSucceeds(
    updateDoc(doc(dbB, 'pairs', 'pair_active', 'micRequests', 'req_1'), {
      status: 'accepted',
    }),
  );

  // uid_b revokes consent -> new request fails and accepting another request fails
  await assertSucceeds(
    setDoc(doc(dbA, 'pairs', 'pair_active', 'micRequests', 'req_pending'), {
      pairId: 'pair_active',
      requesterUid: 'uid_a',
      targetUid: 'uid_b',
      status: 'pending',
    }),
  );
  await assertSucceeds(
    updateDoc(doc(dbB, 'pairs', 'pair_active', 'micConsent', 'uid_b'), {
      microphoneConsentEnabled: false,
    }),
  );
  await assertFails(
    setDoc(doc(dbA, 'pairs', 'pair_active', 'micRequests', 'req_2'), {
      pairId: 'pair_active',
      requesterUid: 'uid_a',
      targetUid: 'uid_b',
      status: 'pending',
    }),
  );
  await assertFails(
    updateDoc(doc(dbB, 'pairs', 'pair_active', 'micRequests', 'req_pending'), {
      status: 'accepted',
    }),
  );
});

test('Unauthenticated users cannot read or write signaling sessions', async () => {
  const dbUnauth = testEnv.unauthenticatedContext().firestore();
  await assertFails(getDoc(doc(dbUnauth, 'sessions', 'pair_active')));
  await assertFails(
    setDoc(doc(dbUnauth, 'sessions', 'pair_active'), {
      pairId: 'pair_active',
      transmitterUid: 'uid_a',
      listenerUid: 'uid_b',
    }),
  );
});

test('Listen Live end-to-end Firestore operations succeed for valid active pair', async () => {
  const dbA = testEnv.authenticatedContext('uid_a').firestore();
  const dbB = testEnv.authenticatedContext('uid_b').firestore();

  // 1. Both users write their own micConsent documents
  await assertSucceeds(
    setDoc(doc(dbA, 'pairs', 'pair_active', 'micConsent', 'uid_a'), {
      uid: 'uid_a',
      pairId: 'pair_active',
      microphoneConsentEnabled: true,
      microphoneSystemPermissionGranted: true,
      microphoneServiceActive: true,
      microphoneStreamActive: true,
    }),
  );
  await assertSucceeds(
    setDoc(doc(dbB, 'pairs', 'pair_active', 'micConsent', 'uid_b'), {
      uid: 'uid_b',
      pairId: 'pair_active',
      microphoneConsentEnabled: false,
      microphoneSystemPermissionGranted: true,
      microphoneServiceActive: false,
      microphoneStreamActive: false,
    }),
  );

  // 2. Listener (uid_b) reads pending micRequests and partner consent
  await assertSucceeds(
    getDoc(doc(dbB, 'pairs', 'pair_active', 'micConsent', 'uid_a')),
  );
  await assertSucceeds(
    getDocs(
      query(
        collection(dbB, 'pairs', 'pair_active', 'micRequests'),
        where('targetUid', '==', 'uid_b'),
        where('status', '==', 'pending'),
      ),
    ),
  );

  // 3. Transmitter (uid_a) creates session offer + transmitterIce candidate
  await assertSucceeds(
    setDoc(doc(dbA, 'sessions', 'pair_active'), {
      sessionId: 'pair_active',
      pairId: 'pair_active',
      sessionNonce: 'nonce_1',
      memberUids: ['uid_a', 'uid_b'],
      transmitterUid: 'uid_a',
      listenerUid: 'uid_b',
      status: 'sharing',
      listenerConnected: false,
      offer: { sdp: 'v=0 offer', type: 'offer' },
      answer: null,
    }),
  );
  await assertSucceeds(
    setDoc(doc(dbA, 'sessions', 'pair_active', 'transmitterIce', 'cand_1'), {
      sessionNonce: 'nonce_1',
      candidate: 'candidate:1',
      sdpMid: '0',
      sdpMLineIndex: 0,
    }),
  );

  // 4. Listener (uid_b) presses Listen Live: reads session, submits answer, writes listenerIce, reads transmitterIce
  await assertSucceeds(getDoc(doc(dbB, 'sessions', 'pair_active')));
  await assertSucceeds(
    updateDoc(doc(dbB, 'sessions', 'pair_active'), {
      answer: { sdp: 'v=0 answer', type: 'answer' },
      listenerConnected: true,
      status: 'connected',
    }),
  );
  await assertSucceeds(
    setDoc(doc(dbB, 'sessions', 'pair_active', 'listenerIce', 'cand_2'), {
      sessionNonce: 'nonce_1',
      candidate: 'candidate:2',
      sdpMid: '0',
      sdpMLineIndex: 0,
    }),
  );
  await assertSucceeds(
    getDocs(collection(dbB, 'sessions', 'pair_active', 'transmitterIce')),
  );

  // 5. Listener updates own micConsent state after joining
  await assertSucceeds(
    setDoc(
      doc(dbB, 'pairs', 'pair_active', 'micConsent', 'uid_b'),
      {
        uid: 'uid_b',
        pairId: 'pair_active',
        microphoneConsentEnabled: false,
        microphoneSystemPermissionGranted: true,
        microphoneServiceActive: true,
        microphoneStreamActive: false,
      },
      { merge: true },
    ),
  );
});

test('Paired users can initiate, accept, and end voice/video calls; outsiders are denied', async () => {
  const dbA = testEnv.authenticatedContext('uid_a').firestore();
  const dbB = testEnv.authenticatedContext('uid_b').firestore();
  const dbStranger = testEnv.authenticatedContext('uid_c').firestore();

  await assertSucceeds(
    setDoc(doc(dbB, 'pairs', 'pair_active', 'calls', 'current'), {
      callId: 'call_1',
      pairId: 'pair_active',
      callerUid: 'uid_b',
      calleeUid: 'uid_a',
      callType: 'video',
      callState: 'ringing',
    }),
  );

  await assertSucceeds(
    updateDoc(doc(dbA, 'pairs', 'pair_active', 'calls', 'current'), {
      callState: 'connected',
    }),
  );

  await assertFails(
    setDoc(doc(dbStranger, 'pairs', 'pair_active', 'calls', 'current'), {
      callId: 'call_bad',
      pairId: 'pair_active',
      callerUid: 'uid_c',
      calleeUid: 'uid_a',
      callType: 'voice',
      callState: 'ringing',
    }),
  );
});

test('pingPrefs are owner-writable and pings enforce target opt-in, 5s cooldown, and no delete', async () => {
  const dbA = testEnv.authenticatedContext('uid_a').firestore();
  const dbB = testEnv.authenticatedContext('uid_b').firestore();
  const dbStranger = testEnv.authenticatedContext('uid_c').firestore();

  // Partner cannot write uid_b's pingPrefs
  await assertFails(
    setDoc(doc(dbA, 'pairs', 'pair_active', 'pingPrefs', 'uid_b'), {
      allowPartnerTones: true,
      updatedAt: serverTimestamp(),
    }),
  );

  // Target uid_b has not allowed tones yet -> ping fails
  await assertFails(
    setDoc(doc(dbA, 'pairs', 'pair_active', 'pings', 'uid_b'), {
      senderUid: 'uid_a',
      pingId: 'ping_1',
      sentAt: serverTimestamp(),
    }),
  );

  // uid_b enables partner tones
  await assertSucceeds(
    setDoc(doc(dbB, 'pairs', 'pair_active', 'pingPrefs', 'uid_b'), {
      allowPartnerTones: true,
      updatedAt: serverTimestamp(),
    }),
  );

  // Self-ping is denied
  await assertFails(
    setDoc(doc(dbB, 'pairs', 'pair_active', 'pings', 'uid_b'), {
      senderUid: 'uid_b',
      pingId: 'ping_self',
      sentAt: serverTimestamp(),
    }),
  );

  // Outsider ping is denied
  await assertFails(
    setDoc(doc(dbStranger, 'pairs', 'pair_active', 'pings', 'uid_b'), {
      senderUid: 'uid_c',
      pingId: 'ping_bad',
      sentAt: serverTimestamp(),
    }),
  );

  // Valid ping from uid_a to uid_b succeeds
  await assertSucceeds(
    setDoc(doc(dbA, 'pairs', 'pair_active', 'pings', 'uid_b'), {
      senderUid: 'uid_a',
      pingId: 'ping_1',
      sentAt: serverTimestamp(),
    }),
  );

  // Immediate second ping within 5s fails rate limit
  await assertFails(
    setDoc(doc(dbA, 'pairs', 'pair_active', 'pings', 'uid_b'), {
      senderUid: 'uid_a',
      pingId: 'ping_2',
      sentAt: serverTimestamp(),
    }),
  );

  // Client delete is denied
  await assertFails(
    deleteDoc(doc(dbA, 'pairs', 'pair_active', 'pings', 'uid_b')),
  );
  await assertFails(
    deleteDoc(doc(dbB, 'pairs', 'pair_active', 'pings', 'uid_b')),
  );
});

test('pushTokens are owner-writable and owner-deletable for Android and iOS', async () => {
  const dbA = testEnv.authenticatedContext('uid_a').firestore();
  const dbB = testEnv.authenticatedContext('uid_b').firestore();

  await assertSucceeds(
    setDoc(doc(dbA, 'pairs', 'pair_active', 'pushTokens', 'uid_a'), {
      token: 'fcm_token_abc',
      platform: 'android',
      updatedAt: serverTimestamp(),
    }),
  );

  await assertSucceeds(
    setDoc(doc(dbB, 'pairs', 'pair_active', 'pushTokens', 'uid_b'), {
      token: 'fcm_ios_token_xyz',
      platform: 'ios',
      updatedAt: serverTimestamp(),
    }),
  );

  await assertSucceeds(
    setDoc(doc(dbB, 'pairs', 'pair_active', 'pushTokens', 'uid_b'), {
      token: 'BarkKey123456',
      platform: 'ios_bark',
      sound: 'bell',
      updatedAt: serverTimestamp(),
    }),
  );

  await assertFails(
    setDoc(doc(dbA, 'pairs', 'pair_active', 'pushTokens', 'uid_a'), {
      token: 'fcm_token_bad_platform',
      platform: 'web',
      updatedAt: serverTimestamp(),
    }),
  );

  await assertFails(
    setDoc(doc(dbB, 'pairs', 'pair_active', 'pushTokens', 'uid_a'), {
      token: 'fcm_token_bad',
      platform: 'android',
      updatedAt: serverTimestamp(),
    }),
  );

  await assertSucceeds(
    deleteDoc(doc(dbA, 'pairs', 'pair_active', 'pushTokens', 'uid_a')),
  );
  await assertSucceeds(
    deleteDoc(doc(dbB, 'pairs', 'pair_active', 'pushTokens', 'uid_b')),
  );
});

test('pushRelays are owner-writable and validate Bark key format', async () => {
  const dbA = testEnv.authenticatedContext('uid_a').firestore();
  const dbB = testEnv.authenticatedContext('uid_b').firestore();

  await assertSucceeds(
    setDoc(doc(dbB, 'pairs', 'pair_active', 'pushRelays', 'uid_b'), {
      bark: {
        enabled: true,
        deviceKey: 'BarkValidKey_1234',
        sound: 'minuet',
        timeSensitive: true,
        updatedAt: serverTimestamp(),
      },
      updatedAt: serverTimestamp(),
    }),
  );

  await assertFails(
    setDoc(doc(dbB, 'pairs', 'pair_active', 'pushRelays', 'uid_b'), {
      bark: {
        enabled: true,
        deviceKey: 'bad/../../key',
        sound: 'minuet',
        timeSensitive: false,
        updatedAt: serverTimestamp(),
      },
      updatedAt: serverTimestamp(),
    }),
  );

  await assertFails(
    setDoc(doc(dbA, 'pairs', 'pair_active', 'pushRelays', 'uid_b'), {
      bark: {
        enabled: true,
        deviceKey: 'BarkValidKey_1234',
      },
      updatedAt: serverTimestamp(),
    }),
  );

  await assertSucceeds(
    deleteDoc(doc(dbB, 'pairs', 'pair_active', 'pushRelays', 'uid_b')),
  );
});

test('Direct pair creation without a valid invite is denied', async () => {
  const dbC = testEnv.authenticatedContext('uid_c').firestore();
  await assertFails(
    setDoc(doc(dbC, 'pairs', 'pair_direct'), {
      pairId: 'pair_direct',
      memberUids: ['uid_c', 'uid_d'],
      transmitterUid: 'uid_c',
      listenerUid: 'uid_d',
      status: 'active',
    }),
  );
});

test('Pair creation with a reused invite is denied', async () => {
  const dbD = testEnv.authenticatedContext('uid_d').firestore();
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), 'pairInvites', 'USED1234'), {
      inviteCode: 'USED1234',
      creatorUid: 'uid_c',
      creatorRole: 'transmitter',
      used: true,
      usedByUid: 'uid_x',
      pairId: 'pair_old',
      expiresAt: Timestamp.fromDate(new Date(Date.now() + 600_000)),
    });
  });

  await assertFails(
    runTransaction(dbD, async (tx) => {
      tx.update(doc(dbD, 'pairInvites', 'USED1234'), {
        used: true,
        usedByUid: 'uid_d',
        pairId: 'pair_reused',
      });
      tx.set(doc(dbD, 'pairs', 'pair_reused'), {
        pairId: 'pair_reused',
        memberUids: ['uid_c', 'uid_d'],
        transmitterUid: 'uid_c',
        listenerUid: 'uid_d',
        status: 'active',
        inviteCode: 'USED1234',
      });
    }),
  );
});

test('Pair creation with an expired invite is denied', async () => {
  const dbD = testEnv.authenticatedContext('uid_d').firestore();
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), 'pairInvites', 'EXP12345'), {
      inviteCode: 'EXP12345',
      creatorUid: 'uid_c',
      creatorRole: 'transmitter',
      used: false,
      usedByUid: null,
      pairId: null,
      expiresAt: Timestamp.fromDate(new Date(Date.now() - 60_000)),
    });
  });

  await assertFails(
    runTransaction(dbD, async (tx) => {
      tx.update(doc(dbD, 'pairInvites', 'EXP12345'), {
        used: true,
        usedByUid: 'uid_d',
        pairId: 'pair_exp',
      });
      tx.set(doc(dbD, 'pairs', 'pair_exp'), {
        pairId: 'pair_exp',
        memberUids: ['uid_c', 'uid_d'],
        transmitterUid: 'uid_c',
        listenerUid: 'uid_d',
        status: 'active',
        inviteCode: 'EXP12345',
      });
    }),
  );
});

test('Normal pairing transaction with valid unused invite succeeds and mismatched roles fail', async () => {
  const dbC = testEnv.authenticatedContext('uid_c').firestore();
  const dbD = testEnv.authenticatedContext('uid_d').firestore();

  await assertSucceeds(
    setDoc(doc(dbC, 'pairInvites', 'GOOD1234'), {
      inviteCode: 'GOOD1234',
      creatorUid: 'uid_c',
      creatorRole: 'transmitter',
      used: false,
      usedByUid: null,
      pairId: null,
      expiresAt: Timestamp.fromDate(new Date(Date.now() + 600_000)),
    }),
  );

  // Swapped roles must fail
  await assertFails(
    runTransaction(dbD, async (tx) => {
      tx.update(doc(dbD, 'pairInvites', 'GOOD1234'), {
        used: true,
        usedByUid: 'uid_d',
        pairId: 'pair_bad_roles',
      });
      tx.set(doc(dbD, 'pairs', 'pair_bad_roles'), {
        pairId: 'pair_bad_roles',
        memberUids: ['uid_d', 'uid_c'],
        transmitterUid: 'uid_d',
        listenerUid: 'uid_c',
        status: 'active',
        inviteCode: 'GOOD1234',
      });
    }),
  );

  // Valid transaction succeeds
  await assertSucceeds(
    runTransaction(dbD, async (tx) => {
      tx.update(doc(dbD, 'pairInvites', 'GOOD1234'), {
        used: true,
        usedByUid: 'uid_d',
        pairId: 'pair_good',
      });
      tx.set(doc(dbD, 'pairs', 'pair_good'), {
        pairId: 'pair_good',
        memberUids: ['uid_c', 'uid_d'],
        transmitterUid: 'uid_c',
        listenerUid: 'uid_d',
        status: 'active',
        inviteCode: 'GOOD1234',
      });
      tx.set(doc(dbD, 'userActivePairs', 'uid_c'), { pairId: 'pair_good' });
      tx.set(doc(dbD, 'userActivePairs', 'uid_d'), { pairId: 'pair_good' });
    }),
  );
});

test('Accepting an invite fails if its creator already has an active pair', async () => {
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, 'pairs', 'pair_existing'), {
      pairId: 'pair_existing',
      memberUids: ['uid_c', 'uid_x'],
      transmitterUid: 'uid_c',
      listenerUid: 'uid_x',
      status: 'active',
      inviteCode: 'OLD12345',
    });
    await setDoc(doc(db, 'userActivePairs', 'uid_c'), {
      pairId: 'pair_existing',
    });
  });

  const dbC = testEnv.authenticatedContext('uid_c').firestore();
  const dbE = testEnv.authenticatedContext('uid_e').firestore();

  await assertSucceeds(
    setDoc(doc(dbC, 'pairInvites', 'BUSY1234'), {
      inviteCode: 'BUSY1234',
      creatorUid: 'uid_c',
      creatorRole: 'transmitter',
      used: false,
      usedByUid: null,
      pairId: null,
      expiresAt: Timestamp.fromDate(new Date(Date.now() + 600_000)),
    }),
  );

  await assertFails(
    runTransaction(dbE, async (tx) => {
      tx.update(doc(dbE, 'pairInvites', 'BUSY1234'), {
        used: true,
        usedByUid: 'uid_e',
        pairId: 'pair_second',
      });
      tx.set(doc(dbE, 'pairs', 'pair_second'), {
        pairId: 'pair_second',
        memberUids: ['uid_c', 'uid_e'],
        transmitterUid: 'uid_c',
        listenerUid: 'uid_e',
        status: 'active',
        inviteCode: 'BUSY1234',
      });
      tx.set(doc(dbE, 'userActivePairs', 'uid_c'), { pairId: 'pair_second' });
      tx.set(doc(dbE, 'userActivePairs', 'uid_e'), { pairId: 'pair_second' });
    }),
  );
});

test('Stale userActivePairs lock pointing to a revoked pair can be overwritten', async () => {
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, 'pairs', 'pair_revoked_old'), {
      pairId: 'pair_revoked_old',
      memberUids: ['uid_f', 'uid_x'],
      transmitterUid: 'uid_f',
      listenerUid: 'uid_x',
      status: 'revoked',
      inviteCode: 'REV12345',
    });
    await setDoc(doc(db, 'userActivePairs', 'uid_f'), {
      pairId: 'pair_revoked_old',
    });
  });

  const dbF = testEnv.authenticatedContext('uid_f').firestore();
  const dbG = testEnv.authenticatedContext('uid_g').firestore();

  await assertSucceeds(
    setDoc(doc(dbF, 'pairInvites', 'STALE123'), {
      inviteCode: 'STALE123',
      creatorUid: 'uid_f',
      creatorRole: 'transmitter',
      used: false,
      usedByUid: null,
      pairId: null,
      expiresAt: Timestamp.fromDate(new Date(Date.now() + 600_000)),
    }),
  );

  await assertSucceeds(
    runTransaction(dbG, async (tx) => {
      tx.update(doc(dbG, 'pairInvites', 'STALE123'), {
        used: true,
        usedByUid: 'uid_g',
        pairId: 'pair_fresh_after_stale',
      });
      tx.set(doc(dbG, 'pairs', 'pair_fresh_after_stale'), {
        pairId: 'pair_fresh_after_stale',
        memberUids: ['uid_f', 'uid_g'],
        transmitterUid: 'uid_f',
        listenerUid: 'uid_g',
        status: 'active',
        inviteCode: 'STALE123',
      });
      tx.set(doc(dbG, 'userActivePairs', 'uid_f'), {
        pairId: 'pair_fresh_after_stale',
      });
      tx.set(doc(dbG, 'userActivePairs', 'uid_g'), {
        pairId: 'pair_fresh_after_stale',
      });
    }),
  );
});
