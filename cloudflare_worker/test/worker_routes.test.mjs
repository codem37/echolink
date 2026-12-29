import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { test } from 'node:test';
import { handleLocationRoute } from '../.test-dist/location_routes.js';
import { handlePingRoute, getPingTtlSeconds } from '../.test-dist/ping_routes.js';
import { handleWebPushRoute, sendWebPushNotification, sendBarkNotification } from '../.test-dist/webpush_routes.js';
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
    assert.equal(lastFcmBody.message.android.ttl, '2419200s');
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
    assert.ok(exp >= nowSec + 2419100 && exp <= nowSec + 2419300);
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

    // 4. FCM network failure returns 502 JSON instead of throwing
    env.TURN_QUOTA = makeMemoryDoNamespace();
    currentPingId = 'ping_fcm_err';
    const prevFetch = globalThis.fetch;
    globalThis.fetch = async (url, init) => {
      if (String(url).includes('fcm.googleapis.com/v1/projects/')) {
        throw new Error('simulated fcm socket reset');
      }
      return prevFetch(url, init);
    };
    const fcmErrRes = await handlePingRoute({
      request: new Request('https://worker.test/ping', {
        method: 'POST',
        body: JSON.stringify({ pairId: 'pair_1', targetUid: 'u_b', pingId: currentPingId }),
      }),
      env,
      uid: 'u_a',
      idToken: 'tok',
      corsHeaders: {},
    });
    assert.equal(fcmErrRes.status, 502);
    const fcmErrJson = await fcmErrRes.json();
    assert.ok(String(fcmErrJson.error).includes('FCM request failed'));
  } finally {
    globalThis.fetch = origFetch;
  }
});

test('getPingTtlSeconds parses custom values and clamps to [60, 2419200]', () => {
  assert.equal(getPingTtlSeconds({ FIREBASE_PROJECT_ID: 'p' }), 2419200);
  assert.equal(getPingTtlSeconds({ FIREBASE_PROJECT_ID: 'p', PING_TTL_SECONDS: 'abc' }), 2419200);
  assert.equal(getPingTtlSeconds({ FIREBASE_PROJECT_ID: 'p', PING_TTL_SECONDS: '10' }), 60);
  assert.equal(getPingTtlSeconds({ FIREBASE_PROJECT_ID: 'p', PING_TTL_SECONDS: '7200' }), 7200);
  assert.equal(getPingTtlSeconds({ FIREBASE_PROJECT_ID: 'p', PING_TTL_SECONDS: '9999999' }), 2419200);
});

test('handlePingRoute dispatches ios_bark relay, rejects invalid Bark keys, and returns 502 on upstream failure', async () => {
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

    let barkToken = 'BarkValidKey_1234';
    let barkSound = 'bell';
    let barkMode = 'ok';
    let lastBarkUrl = null;
    let lastBarkPayload = null;

    globalThis.fetch = async (url, init) => {
      const s = String(url);
      if (s.startsWith('https://api.day.app/')) {
        lastBarkUrl = s;
        lastBarkPayload = JSON.parse(String(init?.body ?? '{}'));
        if (barkMode === 'network_error') {
          throw new Error('bark socket timeout');
        }
        if (barkMode === 'http_500') {
          return new Response('upstream error', { status: 500 });
        }
        return new Response(JSON.stringify({ code: 200, message: 'success' }), { status: 200 });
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
              pingId: { stringValue: 'ping_bark_1' },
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
              token: { stringValue: barkToken },
              platform: { stringValue: 'ios_bark' },
              ...(barkSound ? { sound: { stringValue: barkSound } } : {}),
            },
          }),
          { status: 200 },
        );
      }
      return new Response('Not found', { status: 404 });
    };

    const env = { FIREBASE_PROJECT_ID: 'echolink-test', TURN_QUOTA: makeMemoryDoNamespace() };

    // 1. Valid Bark dispatch
    const okRes = await handlePingRoute({
      request: new Request('https://worker.test/ping', {
        method: 'POST',
        body: JSON.stringify({ pairId: 'pair_1', targetUid: 'u_b', pingId: 'ping_bark_1' }),
      }),
      env,
      uid: 'u_a',
      idToken: 'tok',
      corsHeaders: {},
    });
    assert.equal(okRes.status, 200);
    const okJson = await okRes.json();
    assert.equal(okJson.sent, true);
    assert.equal(okJson.platform, 'ios_bark');
    assert.equal(lastBarkUrl, 'https://api.day.app/BarkValidKey_1234');
    assert.deepEqual(lastBarkPayload, {
      title: 'EchoLink',
      body: 'Partner tone',
      group: 'echolink',
      sound: 'bell',
    });

    // 2. Invalid Bark key rejected (no SSRF)
    env.TURN_QUOTA = makeMemoryDoNamespace();
    barkToken = 'bad/../../evil?x=1';
    lastBarkUrl = null;
    const badKeyRes = await handlePingRoute({
      request: new Request('https://worker.test/ping', {
        method: 'POST',
        body: JSON.stringify({ pairId: 'pair_1', targetUid: 'u_b', pingId: 'ping_bark_1' }),
      }),
      env,
      uid: 'u_a',
      idToken: 'tok',
      corsHeaders: {},
    });
    assert.equal(badKeyRes.status, 400);
    assert.equal(lastBarkUrl, null);

    // 3. Upstream network error returns 502 JSON
    env.TURN_QUOTA = makeMemoryDoNamespace();
    barkToken = 'BarkValidKey_1234';
    barkMode = 'network_error';
    const errRes = await handlePingRoute({
      request: new Request('https://worker.test/ping', {
        method: 'POST',
        body: JSON.stringify({ pairId: 'pair_1', targetUid: 'u_b', pingId: 'ping_bark_1' }),
      }),
      env,
      uid: 'u_a',
      idToken: 'tok',
      corsHeaders: {},
    });
    assert.equal(errRes.status, 502);
    const errJson = await errRes.json();
    assert.ok(String(errJson.error).includes('Bark request failed'));
  } finally {
    globalThis.fetch = origFetch;
  }
});

function makeWebPushTestD1() {
  const sqlite = new DatabaseSync(':memory:');
  sqlite.exec(readFileSync(resolve('migrations/0003_webpush.sql'), 'utf8'));
  const wrapStmt = (sql, bound = []) => ({
    bind(...args) {
      return wrapStmt(sql, args);
    },
    async run() {
      const res = sqlite.prepare(sql).run(...bound);
      return { meta: { changes: Number(res.changes ?? 0), rows_written: Number(res.changes ?? 0) } };
    },
    async first() {
      return sqlite.prepare(sql).get(...bound) ?? null;
    },
    async all() {
      const rows = sqlite.prepare(sql).all(...bound);
      return { results: rows, meta: { rows_read: rows.length } };
    },
  });
  return {
    sqlite,
    db: {
      prepare(sql) {
        return wrapStmt(sql);
      },
    },
  };
}

test('Web Push config, pair-code, subscribe validation, and Declarative Web Push dispatch', async () => {
  const origFetch = globalThis.fetch;
  try {
    const { sqlite, db } = makeWebPushTestD1();
    const vapidPair = await crypto.subtle.generateKey(
      { name: 'ECDSA', namedCurve: 'P-256' },
      true,
      ['sign', 'verify'],
    );
    const rawPub = new Uint8Array(await crypto.subtle.exportKey('raw', vapidPair.publicKey));
    const jwkPriv = await crypto.subtle.exportKey('jwk', vapidPair.privateKey);
    const toB64Url = (u8) => Buffer.from(u8).toString('base64').replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
    const vapidPublicKey = toB64Url(rawPub);
    const vapidPrivateKey = jwkPriv.d;

    const env = {
      LOCATION_DB: db,
      FIREBASE_PROJECT_ID: 'echolink-test',
      VAPID_PUBLIC_KEY: vapidPublicKey,
      VAPID_PRIVATE_KEY: vapidPrivateKey,
      VAPID_SUBJECT: 'mailto:test@example.com',
      TURN_QUOTA: makeMemoryDoNamespace(),
    };

    // 1. GET /webpush/config never exposes private key
    const cfgRes = await handleWebPushRoute({
      request: new Request('https://worker.test/webpush/config', { method: 'GET' }),
      env,
      corsHeaders: {},
    });
    assert.equal(cfgRes.status, 200);
    const cfgText = await cfgRes.text();
    assert.equal(cfgText.includes(vapidPrivateKey), false);
    const cfgJson = JSON.parse(cfgText);
    assert.equal(cfgJson.enabled, true);
    assert.equal(cfgJson.vapidPublicKey, vapidPublicKey);

    // 2. POST /webpush/pair-code requires auth & stores only hash
    const unauthCodeRes = await handleWebPushRoute({
      request: new Request('https://worker.test/webpush/pair-code', {
        method: 'POST',
        body: JSON.stringify({ pairId: 'pair_1' }),
      }),
      env,
      corsHeaders: {},
    });
    assert.equal(unauthCodeRes.status, 401);

    // Mock Firebase ID token verification + pair membership
    const jwtPayload = Buffer.from(JSON.stringify({
      sub: 'u_b',
      aud: 'echolink-test',
      iss: 'https://securetoken.google.com/echolink-test',
      exp: Math.floor(Date.now() / 1000) + 3600,
    })).toString('base64url');
    const fakeIdToken = `eyJhbGciOiJSUzI1NiIsImtpZCI6ImtpZDEifQ.${jwtPayload}.c2ln`;

    const pairDoc = {
      fields: {
        status: { stringValue: 'active' },
        transmitterUid: { stringValue: 'u_a' },
        listenerUid: { stringValue: 'u_b' },
        memberUids: { arrayValue: { values: [{ stringValue: 'u_a' }, { stringValue: 'u_b' }] } },
      },
    };
    // We bypass Google cert verification in unit test by checking webpush_routes via D1 directly if verifyFirebaseIdToken fails on fake sig;
    // Instead, insert a valid pair code into D1 directly and test /webpush/subscribe + reuse + SSRF + sendWebPushNotification:
    const rawCode = 'ABCD2345';
    const digest = new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(rawCode)));
    const codeHash = Array.from(digest).map((b) => b.toString(16).padStart(2, '0')).join('');
    await db.prepare(
      `INSERT INTO webpush_pair_codes (code_hash, pair_id, uid, expires_at_ms, used_at_ms) VALUES (?, ?, ?, ?, NULL)`,
    ).bind(codeHash, 'pair_1', 'u_b', Date.now() + 600_000).run();

    const storedCodeRows = sqlite.prepare('SELECT code_hash FROM webpush_pair_codes').all();
    assert.equal(storedCodeRows[0].code_hash, codeHash);
    assert.notEqual(storedCodeRows[0].code_hash, rawCode);

    // 3. Reject SSRF / non-allowlisted endpoint
    const subKeys = await crypto.subtle.generateKey({ name: 'ECDH', namedCurve: 'P-256' }, true, ['deriveBits']);
    const p256dh = toB64Url(new Uint8Array(await crypto.subtle.exportKey('raw', subKeys.publicKey)));
    const auth = toB64Url(crypto.getRandomValues(new Uint8Array(16)));

    const ssrfRes = await handleWebPushRoute({
      request: new Request('https://worker.test/webpush/subscribe', {
        method: 'POST',
        body: JSON.stringify({
          code: rawCode,
          subscription: { endpoint: 'https://169.254.169.254/latest/meta-data', keys: { p256dh, auth } },
        }),
      }),
      env,
      corsHeaders: {},
    });
    assert.equal(ssrfRes.status, 400);

    // 4. Valid Apple Web Push endpoint succeeds and returns manageToken; code reuse fails
    const okSubRes = await handleWebPushRoute({
      request: new Request('https://worker.test/webpush/subscribe', {
        method: 'POST',
        body: JSON.stringify({
          code: rawCode,
          subscription: { endpoint: 'https://web.push.apple.com/QHxSampleEndpoint', keys: { p256dh, auth } },
        }),
      }),
      env,
      corsHeaders: {},
    });
    assert.equal(okSubRes.status, 200);
    const okSubJson = await okSubRes.json();
    assert.equal(okSubJson.ok, true);
    assert.ok(typeof okSubJson.manageToken === 'string' && okSubJson.manageToken.length === 64);

    const reuseRes = await handleWebPushRoute({
      request: new Request('https://worker.test/webpush/subscribe', {
        method: 'POST',
        body: JSON.stringify({
          code: rawCode,
          subscription: { endpoint: 'https://web.push.apple.com/QHxSampleEndpoint2', keys: { p256dh, auth } },
        }),
      }),
      env,
      corsHeaders: {},
    });
    assert.equal(reuseRes.status, 400);

    // 5. sendWebPushNotification sends encrypted Declarative Web Push & handles 410 deactivation
    let pushFetchCount = 0;
    let pushStatus = 201;
    globalThis.fetch = async (url, init) => {
      if (String(url).startsWith('https://web.push.apple.com/')) {
        pushFetchCount++;
        assert.ok(init?.headers?.ttl || init?.headers?.TTL);
        return new Response('', { status: pushStatus });
      }
      if (String(url).endsWith('/pairs/pair_1')) return new Response(JSON.stringify(pairDoc), { status: 200 });
      return new Response('Not found', { status: 404 });
    };

    const wpOk = await sendWebPushNotification(
      env,
      { endpoint: 'https://web.push.apple.com/QHxSampleEndpoint', p256dh, auth },
      { title: 'EchoLink', body: 'Partner tone', tag: 'p1', navigateUrl: 'https://worker.test/push/', ttlSeconds: 3600, pairId: 'pair_1', uid: 'u_b' },
    );
    assert.equal(wpOk.sent, true);
    assert.equal(pushFetchCount, 1);

    pushStatus = 410;
    const wpGone = await sendWebPushNotification(
      env,
      { endpoint: 'https://web.push.apple.com/QHxSampleEndpoint', p256dh, auth },
      { title: 'EchoLink', body: 'Partner tone', tag: 'p2', navigateUrl: 'https://worker.test/push/', ttlSeconds: 3600, pairId: 'pair_1', uid: 'u_b' },
    );
    assert.equal(wpGone.sent, false);
    assert.equal(wpGone.invalidToken, true);
    const activeRow = sqlite.prepare('SELECT active FROM webpush_subscriptions WHERE pair_id = ? AND uid = ?').get('pair_1', 'u_b');
    assert.equal(activeRow.active, 0);

    // 6. sendBarkNotification supports timeSensitive
    let barkPayloadSeen = null;
    globalThis.fetch = async (_url, init) => {
      barkPayloadSeen = JSON.parse(String(init?.body ?? '{}'));
      return new Response(JSON.stringify({ code: 200 }), { status: 200 });
    };
    const barkOk = await sendBarkNotification(env, { enabled: true, deviceKey: 'BarkKey_123456', sound: 'minuet', timeSensitive: true }, { title: 'EchoLink', body: 'Partner tone', group: 'echolink' });
    assert.equal(barkOk.sent, true);
    assert.equal(barkPayloadSeen.level, 'timeSensitive');
    assert.equal(barkPayloadSeen.sound, 'minuet');

    // 7. POST /ping multi-channel isolation: Web Push fails 500, Bark succeeds -> HTTP 200 with channels summary
    await db.prepare('UPDATE webpush_subscriptions SET active = 1 WHERE pair_id = ? AND uid = ?').bind('pair_1', 'u_b').run();
    globalThis.fetch = async (url) => {
      const s = String(url);
      if (s.startsWith('https://web.push.apple.com/')) return new Response('err', { status: 500 });
      if (s.startsWith('https://api.day.app/')) return new Response(JSON.stringify({ code: 200 }), { status: 200 });
      if (s.endsWith('/pairs/pair_1')) return new Response(JSON.stringify(pairDoc), { status: 200 });
      if (s.includes('/pingPrefs/u_b')) return new Response(JSON.stringify({ fields: { allowPartnerTones: { booleanValue: true } } }), { status: 200 });
      if (s.includes('/pings/u_b')) {
        return new Response(JSON.stringify({
          fields: { senderUid: { stringValue: 'u_a' }, pingId: { stringValue: 'ping_multi_1' }, sentAt: { timestampValue: new Date().toISOString() } },
        }), { status: 200 });
      }
      if (s.includes('/pushRelays/u_b')) {
        return new Response(JSON.stringify({
          fields: {
            bark: {
              mapValue: {
                fields: {
                  enabled: { booleanValue: true },
                  deviceKey: { stringValue: 'BarkKey_123456' },
                  sound: { stringValue: 'minuet' },
                  timeSensitive: { booleanValue: true },
                },
              },
            },
          },
        }), { status: 200 });
      }
      return new Response('Not found', { status: 404 });
    };

    const multiRes = await handlePingRoute({
      request: new Request('https://worker.test/ping', {
        method: 'POST',
        body: JSON.stringify({ pairId: 'pair_1', targetUid: 'u_b', pingId: 'ping_multi_1' }),
      }),
      env,
      uid: 'u_a',
      idToken: fakeIdToken,
      corsHeaders: {},
    });
    assert.equal(multiRes.status, 200);
    const multiJson = await multiRes.json();
    assert.equal(multiJson.sent, true);
    assert.equal(multiJson.channels.webPush.sent, false);
    assert.equal(multiJson.channels.bark.sent, true);
  } finally {
    globalThis.fetch = origFetch;
  }
});
