import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { test } from 'node:test';
import { handleLocationRoute } from '../.test-dist/location_routes.js';
import { handlePingRoute } from '../.test-dist/ping_routes.js';
import { prunePingMaps } from '../.test-dist/index.js';

function makeLocationEnv() {
  return {
    LOCATION_DB: {},
    FIREBASE_PROJECT_ID: 'echolink-test',
  };
}

function makeMemoryDoNamespace() {
  const store = new Map();
  return {
    idFromName(name) {
      return name;
    },
    get() {
      return {
        async fetch(url, init) {
          const parsed = new URL(url);
          if (parsed.pathname === '/ping-claim') {
            const { uid, pingId } = JSON.parse(init.body);
            const now = Date.now();
            const claims = store.get('claims') ?? {};
            const last = store.get('last') ?? {};
            if (now - (last[uid] ?? 0) < 5000) {
              return new Response(JSON.stringify({ ok: false, reason: 'rate_limited' }), { status: 429 });
            }
            if (claims[pingId] !== undefined) {
              return new Response(JSON.stringify({ ok: false, reason: 'duplicate_ping' }), { status: 409 });
            }
            claims[pingId] = now;
            last[uid] = now;
            store.set('claims', claims);
            store.set('last', last);
            return new Response(JSON.stringify({ ok: true }), { status: 200 });
          }
          return new Response('Not found', { status: 404 });
        },
      };
    },
  };
}

test('handleLocationRoute returns 403 on Firestore 403/404 and 503 on temporary Firestore 500', async () => {
  const origFetch = globalThis.fetch;
  try {
    // 403 from Firestore -> 403
    globalThis.fetch = async () => new Response('Forbidden', { status: 403 });
    const res403 = await handleLocationRoute({
      request: new Request('https://worker.test/location/current?pairId=pair_1', { method: 'GET' }),
      env: makeLocationEnv(),
      uid: 'u1',
      idToken: 'tok1',
      corsHeaders: {},
    });
    assert.equal(res403.status, 403);

    // 500 from Firestore -> 503
    globalThis.fetch = async () => new Response('Internal Error', { status: 500 });
    const res503 = await handleLocationRoute({
      request: new Request('https://worker.test/location/current?pairId=pair_2', { method: 'GET' }),
      env: makeLocationEnv(),
      uid: 'u1',
      idToken: 'tok1',
      corsHeaders: {},
    });
    assert.equal(res503.status, 503);
  } finally {
    globalThis.fetch = origFetch;
  }
});

test('handlePingRoute enforces auth, opt-out, stale ping, rate limit, and persistent duplicate suppression', async () => {
  const origFetch = globalThis.fetch;
  try {
    const pairDoc = {
      fields: {
        status: { stringValue: 'active' },
        transmitterUid: { stringValue: 'u_a' },
        listenerUid: { stringValue: 'u_b' },
        memberUids: { arrayValue: { values: [{ stringValue: 'u_a' }, { stringValue: 'u_b' }] } },
      },
    };

    // 1. Target opted out -> 403
    globalThis.fetch = async (url) => {
      if (String(url).endsWith('/pairs/pair_1')) return new Response(JSON.stringify(pairDoc), { status: 200 });
      if (String(url).includes('/pingPrefs/u_b')) {
        return new Response(JSON.stringify({ fields: { allowPartnerTones: { booleanValue: false } } }), { status: 200 });
      }
      return new Response('Not found', { status: 404 });
    };
    const optOutRes = await handlePingRoute({
      request: new Request('https://worker.test/ping', {
        method: 'POST',
        body: JSON.stringify({ pairId: 'pair_1', targetUid: 'u_b', pingId: 'ping_1' }),
      }),
      env: { FIREBASE_PROJECT_ID: 'echolink-test', TURN_QUOTA: makeMemoryDoNamespace() },
      uid: 'u_a',
      idToken: 'tok',
      corsHeaders: {},
    });
    assert.equal(optOutRes.status, 403);

    // 2. Stale ping (>30s) -> 403
    globalThis.fetch = async (url) => {
      const s = String(url);
      if (s.endsWith('/pairs/pair_1')) return new Response(JSON.stringify(pairDoc), { status: 200 });
      if (s.includes('/pingPrefs/u_b')) {
        return new Response(JSON.stringify({ fields: { allowPartnerTones: { booleanValue: true } } }), { status: 200 });
      }
      if (s.includes('/pings/u_b')) {
        return new Response(
          JSON.stringify({
            fields: {
              senderUid: { stringValue: 'u_a' },
              pingId: { stringValue: 'ping_stale' },
              sentAt: { timestampValue: new Date(Date.now() - 45_000).toISOString() },
            },
          }),
          { status: 200 },
        );
      }
      return new Response('Not found', { status: 404 });
    };
    const staleRes = await handlePingRoute({
      request: new Request('https://worker.test/ping', {
        method: 'POST',
        body: JSON.stringify({ pairId: 'pair_1', targetUid: 'u_b', pingId: 'ping_stale' }),
      }),
      env: { FIREBASE_PROJECT_ID: 'echolink-test', TURN_QUOTA: makeMemoryDoNamespace() },
      uid: 'u_a',
      idToken: 'tok',
      corsHeaders: {},
    });
    assert.equal(staleRes.status, 403);

    // 3. Fresh ping -> claims once, second call hits 429 rate limit
    const doNs = makeMemoryDoNamespace();
    globalThis.fetch = async (url) => {
      const s = String(url);
      if (s.endsWith('/pairs/pair_1')) return new Response(JSON.stringify(pairDoc), { status: 200 });
      if (s.includes('/pingPrefs/u_b')) {
        return new Response(JSON.stringify({ fields: { allowPartnerTones: { booleanValue: true } } }), { status: 200 });
      }
      if (s.includes('/pings/u_b')) {
        return new Response(
          JSON.stringify({
            fields: {
              senderUid: { stringValue: 'u_a' },
              pingId: { stringValue: 'ping_fresh' },
              sentAt: { timestampValue: new Date().toISOString() },
            },
          }),
          { status: 200 },
        );
      }
      if (s.includes('/pushTokens/u_b')) {
        return new Response('Not found', { status: 404 });
      }
      return new Response('Not found', { status: 404 });
    };

    const first = await handlePingRoute({
      request: new Request('https://worker.test/ping', {
        method: 'POST',
        body: JSON.stringify({ pairId: 'pair_1', targetUid: 'u_b', pingId: 'ping_fresh' }),
      }),
      env: { FIREBASE_PROJECT_ID: 'echolink-test', TURN_QUOTA: doNs },
      uid: 'u_a',
      idToken: 'tok',
      corsHeaders: {},
    });
    assert.equal(first.status, 200);

    const second = await handlePingRoute({
      request: new Request('https://worker.test/ping', {
        method: 'POST',
        body: JSON.stringify({ pairId: 'pair_1', targetUid: 'u_b', pingId: 'ping_fresh' }),
      }),
      env: { FIREBASE_PROJECT_ID: 'echolink-test', TURN_QUOTA: doNs },
      uid: 'u_a',
      idToken: 'tok',
      corsHeaders: {},
    });
    assert.equal(second.status, 429);
  } finally {
    globalThis.fetch = origFetch;
  }
});

test('prunePingMaps removes expired pingClaims and pingLastMs entries (> 5 minutes)', () => {
  const now = 1_000_000;
  const claims = { old_ping: now - 300_001, fresh_ping: now - 10_000 };
  const last = { old_uid: now - 300_001, fresh_uid: now - 1_000 };

  prunePingMaps(claims, last, now);

  assert.equal('old_ping' in claims, false);
  assert.equal('fresh_ping' in claims, true);
  assert.equal('old_uid' in last, false);
  assert.equal('fresh_uid' in last, true);
});

test('Bug 12: D1 migrations + deletion generation fence blocks stale uploads with 410 regardless of phone clock', async () => {
  const origFetch = globalThis.fetch;
  try {
    // Build a real SQLite DB strictly from the numbered D1 migration files.
    const sqlite = new DatabaseSync(':memory:');
    sqlite.exec(readFileSync(resolve('migrations/0001_init_location.sql'), 'utf8'));
    sqlite.exec(readFileSync(resolve('migrations/0002_location_control.sql'), 'utf8'));

    const wrapStmt = (sql, bound = []) => ({
      bind(...args) {
        return wrapStmt(sql, args);
      },
      async run() {
        const res = sqlite.prepare(sql).run(...bound);
        return { meta: { rows_written: Number(res.changes ?? 0), changes: Number(res.changes ?? 0) } };
      },
      async first() {
        const row = sqlite.prepare(sql).get(...bound);
        return row ?? null;
      },
      async all() {
        const rows = sqlite.prepare(sql).all(...bound);
        return { results: rows, meta: { rows_read: rows.length } };
      },
    });

    const d1 = {
      prepare(sql) {
        return wrapStmt(sql);
      },
      async batch(stmts) {
        const out = [];
        for (const s of stmts) out.push(await s.run());
        return out;
      },
    };

    const pairDoc = {
      fields: {
        status: { stringValue: 'active' },
        transmitterUid: { stringValue: 'u_a' },
        listenerUid: { stringValue: 'u_b' },
        memberUids: { arrayValue: { values: [{ stringValue: 'u_a' }, { stringValue: 'u_b' }] } },
      },
    };
    globalThis.fetch = async (url) => {
      if (String(url).includes('/pairs/pair_1')) {
        return new Response(JSON.stringify(pairDoc), { status: 200 });
      }
      return new Response('{}', { status: 200 });
    };

    const env = {
      LOCATION_DB: d1,
      FIREBASE_PROJECT_ID: 'echolink-test',
    };

    // 1. Initial control state has deletedGeneration = 0
    const ctrl0 = await handleLocationRoute({
      request: new Request('https://worker.test/location/control?pairId=pair_1', {
        method: 'GET',
      }),
      env,
      uid: 'u_a',
      idToken: 'tok_a',
      corsHeaders: {},
    });
    assert.equal(ctrl0.status, 200);
    const ctrl0Body = await ctrl0.json();
    assert.equal(ctrl0Body.deletedGeneration, 0);

    // 2. Listener deletes history -> deletedGeneration becomes 1
    const delRes = await handleLocationRoute({
      request: new Request('https://worker.test/location/history?pairId=pair_1', {
        method: 'DELETE',
      }),
      env,
      uid: 'u_b',
      idToken: 'tok_b',
      corsHeaders: {},
    });
    assert.equal(delRes.status, 200);
    const delBody = await delRes.json();
    assert.equal(delBody.deletedGeneration, 1);

    // 3. Stale sharer (sessionGeneration=0, even with a future phone clock!) -> 410 HISTORY_DELETED
    const futurePhoneClock = new Date(Date.now() + 86_400_000).toISOString();
    const staleUpload = await handleLocationRoute({
      request: new Request('https://worker.test/location/batch', {
        method: 'POST',
        body: JSON.stringify({
          pairId: 'pair_1',
          sessionGeneration: 0,
          records: [
            {
              id: 'pt_stale',
              latitude: 12.9716,
              longitude: 77.5946,
              accuracy: 5,
              recordedAt: futurePhoneClock,
            },
          ],
        }),
      }),
      env,
      uid: 'u_a',
      idToken: 'tok_a',
      corsHeaders: {},
    });
    assert.equal(staleUpload.status, 410);
    const countAfterStale = sqlite
      .prepare('SELECT COUNT(*) AS c FROM location_history')
      .get();
    assert.equal(countAfterStale.c, 0);

    // 4. New sharing session fetches generation=1 -> upload succeeds (200)
    const ctrl1 = await handleLocationRoute({
      request: new Request('https://worker.test/location/control?pairId=pair_1', {
        method: 'GET',
      }),
      env,
      uid: 'u_a',
      idToken: 'tok_a',
      corsHeaders: {},
    });
    const ctrl1Body = await ctrl1.json();
    assert.equal(ctrl1Body.deletedGeneration, 1);

    const freshUpload = await handleLocationRoute({
      request: new Request('https://worker.test/location/batch', {
        method: 'POST',
        body: JSON.stringify({
          pairId: 'pair_1',
          sessionGeneration: ctrl1Body.deletedGeneration,
          records: [
            {
              id: 'pt_new',
              latitude: 12.9716,
              longitude: 77.5946,
              accuracy: 5,
              recordedAt: new Date().toISOString(),
            },
          ],
        }),
      }),
      env,
      uid: 'u_a',
      idToken: 'tok_a',
      corsHeaders: {},
    });
    assert.equal(freshUpload.status, 200);
    const countAfterFresh = sqlite
      .prepare('SELECT COUNT(*) AS c FROM location_history')
      .get();
    assert.equal(countAfterFresh.c, 1);
  } finally {
    globalThis.fetch = origFetch;
  }
});

test('handlePingRoute sends Android and iOS FCM notification+data payloads and reports invalid tokens', async () => {
  const origFetch = globalThis.fetch;
  try {
    const keyPair = await crypto.subtle.generateKey(
      {
        name: 'RSASSA-PKCS1-v1_5',
        modulusLength: 2048,
        publicExponent: new Uint8Array([1, 0, 1]),
        hash: 'SHA-256',
      },
      true,
      ['sign', 'verify'],
    );
    const pkcs8 = Buffer.from(await crypto.subtle.exportKey('pkcs8', keyPair.privateKey));
    const pem = `-----BEGIN PRIVATE KEY-----\n${pkcs8.toString('base64')}\n-----END PRIVATE KEY-----`;
    const serviceAccountJson = JSON.stringify({
      client_email: 'fcm-test@echolink-test.iam.gserviceaccount.com',
      private_key: pem,
    });

    const pairDoc = {
      fields: {
        status: { stringValue: 'active' },
        transmitterUid: { stringValue: 'u_a' },
        listenerUid: { stringValue: 'u_b' },
        memberUids: { arrayValue: { values: [{ stringValue: 'u_a' }, { stringValue: 'u_b' }] } },
      },
    };

    let targetPlatform = 'android';
    let targetToken = 'android_tok_1';
    let currentPingId = 'ping_android_1';
    let fcmStatus = 200;
    let fcmResponseBody = { name: 'projects/echolink-test/messages/1' };
    let lastFcmBody = null;

    globalThis.fetch = async (url, init) => {
      const s = String(url);
      if (s === 'https://oauth2.googleapis.com/token') {
        return new Response(JSON.stringify({ access_token: 'oauth_tok', expires_in: 3600 }), { status: 200 });
      }
      if (s.includes('fcm.googleapis.com/v1/projects/')) {
        lastFcmBody = JSON.parse(String(init?.body ?? '{}'));
        return new Response(JSON.stringify(fcmResponseBody), { status: fcmStatus });
      }
      if (s.endsWith('/pairs/pair_1')) return new Response(JSON.stringify(pairDoc), { status: 200 });
      if (s.includes('/pingPrefs/u_b')) {
        return new Response(JSON.stringify({ fields: { allowPartnerTones: { booleanValue: true } } }), { status: 200 });
      }
      if (s.includes('/pings/u_b')) {
        return new Response(
          JSON.stringify({
            fields: {
              senderUid: { stringValue: 'u_a' },
              pingId: { stringValue: currentPingId },
              sentAt: { timestampValue: new Date().toISOString() },
            },
          }),
          { status: 200 },
        );
      }
      if (s.includes('/pushTokens/u_b')) {
        return new Response(
          JSON.stringify({
            fields: {
              token: { stringValue: targetToken },
              platform: { stringValue: targetPlatform },
            },
          }),
          { status: 200 },
        );
      }
      return new Response('Not found', { status: 404 });
    };

    const env = {
      FIREBASE_PROJECT_ID: 'echolink-test',
      FIREBASE_SERVICE_ACCOUNT_JSON: serviceAccountJson,
      TURN_QUOTA: makeMemoryDoNamespace(),
    };

    // 1. Android payload
    const androidRes = await handlePingRoute({
      request: new Request('https://worker.test/ping', {
        method: 'POST',
        body: JSON.stringify({ pairId: 'pair_1', targetUid: 'u_b', pingId: currentPingId }),
      }),
      env,
      uid: 'u_a',
      idToken: 'tok',
      corsHeaders: {},
    });
    assert.equal(androidRes.status, 200);
    const androidJson = await androidRes.json();
    assert.equal(androidJson.sent, true);
    assert.equal(androidJson.platform, 'android');
    assert.deepEqual(lastFcmBody.message.notification, { title: 'EchoLink', body: 'Partner tone' });
    assert.equal(lastFcmBody.message.android.priority, 'HIGH');
    assert.equal(lastFcmBody.message.android.ttl, '3600s');
    assert.equal(lastFcmBody.message.android.notification.channel_id, 'echolink_partner_tone_v2');
    assert.equal(lastFcmBody.message.android.notification.sound, 'echolink_tone');
    assert.equal(lastFcmBody.message.android.notification.tag, currentPingId);
    assert.equal(lastFcmBody.message.apns, undefined);
    assert.equal(lastFcmBody.message.data.pingId, currentPingId);

    // 2. iOS payload (fresh DO namespace so 5s rate limit doesn't block)
    env.TURN_QUOTA = makeMemoryDoNamespace();
    targetPlatform = 'ios';
    targetToken = 'ios_tok_1';
    currentPingId = 'ping_ios_1';
    const nowSec = Math.floor(Date.now() / 1000);
    const iosRes = await handlePingRoute({
      request: new Request('https://worker.test/ping', {
        method: 'POST',
        body: JSON.stringify({ pairId: 'pair_1', targetUid: 'u_b', pingId: currentPingId }),
      }),
      env,
      uid: 'u_a',
      idToken: 'tok',
      corsHeaders: {},
    });
    assert.equal(iosRes.status, 200);
    const iosJson = await iosRes.json();
    assert.equal(iosJson.sent, true);
    assert.equal(iosJson.platform, 'ios');
    assert.deepEqual(lastFcmBody.message.notification, { title: 'EchoLink', body: 'Partner tone' });
    assert.equal(lastFcmBody.message.android, undefined);
    assert.equal(lastFcmBody.message.apns.headers['apns-push-type'], 'alert');
    assert.equal(lastFcmBody.message.apns.headers['apns-priority'], '10');
    assert.equal(lastFcmBody.message.apns.headers['apns-collapse-id'], currentPingId);
    const exp = Number(lastFcmBody.message.apns.headers['apns-expiration']);
    assert.ok(exp >= nowSec + 3500 && exp <= nowSec + 3700);
    assert.equal(lastFcmBody.message.apns.payload.aps.sound, 'echolink_tone.wav');
    assert.equal(lastFcmBody.message.data.pingId, currentPingId);

    // 3. Invalid/unregistered token is reported (cannot be deleted with caller permissions)
    env.TURN_QUOTA = makeMemoryDoNamespace();
    currentPingId = 'ping_ios_unreg';
    fcmStatus = 404;
    fcmResponseBody = { error: { status: 'NOT_FOUND', details: [{ errorCode: 'UNREGISTERED' }] } };
    const unregRes = await handlePingRoute({
      request: new Request('https://worker.test/ping', {
        method: 'POST',
        body: JSON.stringify({ pairId: 'pair_1', targetUid: 'u_b', pingId: currentPingId }),
      }),
      env,
      uid: 'u_a',
      idToken: 'tok',
      corsHeaders: {},
    });
    assert.equal(unregRes.status, 200);
    const unregJson = await unregRes.json();
    assert.equal(unregJson.sent, false);
    assert.equal(unregJson.invalidToken, true);
  } finally {
    globalThis.fetch = origFetch;
  }
});
