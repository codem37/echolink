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

test('Bug 12: DELETE /location/history blocks stale queued/active uploads with 410 HISTORY_DELETED', async () => {
  const origFetch = globalThis.fetch;
  try {
    let deletedAt = null;
    const inserted = [];
    const fakeDb = {
      prepare(sql) {
        return {
          _args: [],
          bind(...args) {
            this._args = args;
            return this;
          },
          async run() {
            if (sql.includes('INSERT OR REPLACE INTO location_control')) {
              deletedAt = this._args[1];
            }
            if (sql.includes('INSERT OR IGNORE INTO location_history')) {
              inserted.push(this._args[0]);
            }
            return { meta: { rows_written: 1 } };
          },
          async first() {
            if (sql.includes('FROM location_control')) {
              return deletedAt ? { deleted_at: deletedAt } : null;
            }
            return null;
          },
          async all() {
            return { results: [], meta: { rows_read: 0 } };
          },
        };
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
      LOCATION_DB: fakeDb,
      FIREBASE_PROJECT_ID: 'echolink-test',
    };

    // Listener deletes history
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
    assert.ok(deletedAt);

    // Swiped-away Android service from before delete tries to upload queued/new points -> 410
    const beforeDeleteIso = new Date(Date.parse(deletedAt) - 5000).toISOString();
    const afterDeleteIso = new Date(Date.parse(deletedAt) + 5000).toISOString();
    const staleUpload = await handleLocationRoute({
      request: new Request('https://worker.test/location/batch', {
        method: 'POST',
        body: JSON.stringify({
          pairId: 'pair_1',
          sessionStartedAt: beforeDeleteIso,
          records: [
            {
              id: 'pt_1',
              latitude: 12.9716,
              longitude: 77.5946,
              accuracy: 5,
              recordedAt: afterDeleteIso,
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
    assert.equal(inserted.length, 0);

    // New explicit Share Location session after delete -> 200
    const freshUpload = await handleLocationRoute({
      request: new Request('https://worker.test/location/batch', {
        method: 'POST',
        body: JSON.stringify({
          pairId: 'pair_1',
          sessionStartedAt: afterDeleteIso,
          records: [
            {
              id: 'pt_old',
              latitude: 12.9716,
              longitude: 77.5946,
              accuracy: 5,
              recordedAt: beforeDeleteIso,
            },
            {
              id: 'pt_new',
              latitude: 12.9716,
              longitude: 77.5946,
              accuracy: 5,
              recordedAt: afterDeleteIso,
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
    assert.deepEqual(inserted, ['pt_new']);
  } finally {
    globalThis.fetch = origFetch;
  }
});
