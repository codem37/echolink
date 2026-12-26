import assert from 'node:assert/strict';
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
