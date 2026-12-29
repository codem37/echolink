/**
 * Safari Web Push (VAPID + Declarative Web Push) & Bark relay helpers/routes.
 */

import { extractBearerToken, FirestoreAuthError, verifyFirebaseIdToken, verifyFirestorePairMembership } from './auth';

export interface WebPushEnv {
  LOCATION_DB?: D1Database;
  FIREBASE_PROJECT_ID: string;
  VAPID_PUBLIC_KEY?: string;
  VAPID_PRIVATE_KEY?: string;
  VAPID_SUBJECT?: string;
  BARK_SERVER_URL?: string;
  PING_TTL_SECONDS?: string;
}

export interface WebPushSubscriptionRecord {
  pairId: string;
  uid: string;
  endpoint: string;
  p256dh: string;
  auth: string;
  updatedAtMs: number;
}

export interface BarkRelayConfig {
  enabled: boolean;
  deviceKey: string;
  sound?: string;
  timeSensitive?: boolean;
}

export interface ChannelDispatchResult {
  sent: boolean;
  invalidToken?: boolean;
  retryable?: boolean;
  status?: number;
  reason?: string;
}

const BARK_KEY_REGEX = /^[A-Za-z0-9_-]{8,128}$/;
const BARK_SOUND_REGEX = /^[A-Za-z0-9._-]{0,64}$/;
const DEFAULT_BARK_SERVER_URL = 'https://api.day.app';
const BASE64URL_REGEX = /^[A-Za-z0-9_-]+$/;
const PAIR_CODE_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const PAIR_CODE_TTL_MS = 10 * 60 * 1000;
const RATE_WINDOW_MS = 60_000;
const ipRateMap = new Map<string, { count: number; windowStart: number }>();

function isRateLimitedKey(key: string, maxPerMin = 20): boolean {
  const now = Date.now();
  const entry = ipRateMap.get(key);
  if (!entry || now - entry.windowStart > RATE_WINDOW_MS) {
    ipRateMap.set(key, { count: 1, windowStart: now });
    return false;
  }
  if (entry.count >= maxPerMin) return true;
  entry.count++;
  return false;
}

export function validateBarkConfig(raw: unknown): BarkRelayConfig | null {
  if (!raw || typeof raw !== 'object') return null;
  const obj = raw as Record<string, unknown>;
  const enabled = obj.enabled === true;
  const deviceKey = typeof obj.deviceKey === 'string' ? obj.deviceKey.trim() : '';
  const sound = typeof obj.sound === 'string' ? obj.sound.trim() : '';
  const timeSensitive = obj.timeSensitive === true;
  if (!enabled || !BARK_KEY_REGEX.test(deviceKey)) return null;
  if (sound && !BARK_SOUND_REGEX.test(sound)) return null;
  return { enabled, deviceKey, sound, timeSensitive };
}

export function validatePushEndpoint(rawEndpoint: unknown): { ok: true; endpoint: string } | { ok: false; reason: string } {
  if (typeof rawEndpoint !== 'string') {
    return { ok: false, reason: 'Endpoint must be a string.' };
  }
  const trimmed = rawEndpoint.trim();
  if (!trimmed || trimmed.length > 2048) {
    return { ok: false, reason: 'Invalid endpoint length.' };
  }
  let url: URL;
  try {
    url = new URL(trimmed);
  } catch {
    return { ok: false, reason: 'Invalid endpoint URL.' };
  }
  if (url.protocol !== 'https:') {
    return { ok: false, reason: 'Endpoint must use HTTPS.' };
  }
  if (url.username || url.password) {
    return { ok: false, reason: 'Endpoint must not contain credentials.' };
  }
  if (url.port && url.port !== '443') {
    return { ok: false, reason: 'Endpoint must use default HTTPS port.' };
  }
  const host = url.hostname.toLowerCase();
  if (
    host === 'localhost' ||
    /^\d{1,3}(\.\d{1,3}){3}$/.test(host) ||
    host.includes(':')
  ) {
    return { ok: false, reason: 'IP literals and localhost are not allowed.' };
  }
  const allowed =
    host === 'fcm.googleapis.com' ||
    host.endsWith('.push.apple.com') ||
    host.endsWith('.push.services.mozilla.com') ||
    host.endsWith('.notify.windows.com');
  if (!allowed) {
    return { ok: false, reason: 'Push endpoint host is not in allowlist.' };
  }
  return { ok: true, endpoint: url.toString() };
}

export function validatePushSubscriptionKeys(keys: unknown): { ok: true; p256dh: string; auth: string } | { ok: false; reason: string } {
  if (!keys || typeof keys !== 'object') {
    return { ok: false, reason: 'Subscription keys are required.' };
  }
  const k = keys as Record<string, unknown>;
  const p256dh = typeof k.p256dh === 'string' ? k.p256dh.trim() : '';
  const auth = typeof k.auth === 'string' ? k.auth.trim() : '';
  if (!BASE64URL_REGEX.test(p256dh) || p256dh.length < 60 || p256dh.length > 128) {
    return { ok: false, reason: 'Invalid p256dh key.' };
  }
  if (!BASE64URL_REGEX.test(auth) || auth.length < 16 || auth.length > 48) {
    return { ok: false, reason: 'Invalid auth key.' };
  }
  return { ok: true, p256dh, auth };
}

async function sha256Hex(input: string): Promise<string> {
  const bytes = new TextEncoder().encode(input);
  const digest = await crypto.subtle.digest('SHA-256', bytes);
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
}

function generateRandomCode(len = 8): string {
  const bytes = new Uint8Array(len);
  crypto.getRandomValues(bytes);
  let out = '';
  for (let i = 0; i < len; i++) {
    out += PAIR_CODE_ALPHABET[bytes[i] % PAIR_CODE_ALPHABET.length];
  }
  return out;
}

function generateManageToken(): string {
  const bytes = new Uint8Array(32);
  crypto.getRandomValues(bytes);
  return Array.from(bytes)
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
}

export async function getActiveWebPushSubscription(
  db: D1Database | undefined,
  pairId: string,
  uid: string,
): Promise<WebPushSubscriptionRecord | null> {
  if (!db) return null;
  try {
    const row = await db
      .prepare(
        `SELECT pair_id, uid, endpoint, p256dh, auth, updated_at_ms
         FROM webpush_subscriptions
         WHERE pair_id = ? AND uid = ? AND active = 1
         LIMIT 1`,
      )
      .bind(pairId, uid)
      .first<{
        pair_id: string;
        uid: string;
        endpoint: string;
        p256dh: string;
        auth: string;
        updated_at_ms: number;
      }>();
    if (!row) return null;
    return {
      pairId: row.pair_id,
      uid: row.uid,
      endpoint: row.endpoint,
      p256dh: row.p256dh,
      auth: row.auth,
      updatedAtMs: row.updated_at_ms,
    };
  } catch {
    return null;
  }
}

export async function deactivateWebPushSubscription(
  db: D1Database | undefined,
  pairId: string,
  uid: string,
): Promise<void> {
  if (!db) return;
  try {
    await db
      .prepare(
        `UPDATE webpush_subscriptions SET active = 0, updated_at_ms = ? WHERE pair_id = ? AND uid = ?`,
      )
      .bind(Date.now(), pairId, uid)
      .run();
  } catch {
    // Ignore if table not yet migrated.
  }
}

export async function sendWebPushNotification(
  env: WebPushEnv,
  subscription: { endpoint: string; p256dh: string; auth: string },
  params: {
    title: string;
    body: string;
    tag: string;
    navigateUrl: string;
    ttlSeconds: number;
    pairId?: string;
    uid?: string;
  },
): Promise<ChannelDispatchResult> {
  if (!env.VAPID_PUBLIC_KEY || !env.VAPID_PRIVATE_KEY || !env.VAPID_SUBJECT) {
    return { sent: false, reason: 'VAPID keys are not configured on Worker.' };
  }

  const endpointCheck = validatePushEndpoint(subscription.endpoint);
  if (!endpointCheck.ok) {
    return { sent: false, invalidToken: true, reason: endpointCheck.reason };
  }

  const safeTtl = Math.min(2419200, Math.max(60, Math.floor(params.ttlSeconds)));
  const messageBody = JSON.stringify({
    web_push: 8030,
    notification: {
      title: params.title,
      body: params.body,
      navigate: params.navigateUrl,
      tag: params.tag,
    },
  });

  let payload: {
    headers: Record<string, string>;
    method: string;
    body: Uint8Array;
  };
  try {
    const { buildPushPayload } = await import('@block65/webcrypto-web-push');
    payload = await buildPushPayload(
      {
        data: messageBody,
        options: {
          ttl: safeTtl,
          urgency: 'high',
        },
      },
      {
        endpoint: endpointCheck.endpoint,
        expirationTime: null,
        keys: {
          p256dh: subscription.p256dh,
          auth: subscription.auth,
        },
      },
      {
        subject: env.VAPID_SUBJECT,
        publicKey: env.VAPID_PUBLIC_KEY,
        privateKey: env.VAPID_PRIVATE_KEY,
      },
    );
  } catch (err) {
    const msg = err instanceof Error ? err.message : 'Web Push encryption failed.';
    return { sent: false, retryable: false, reason: msg };
  }

  let res: Response;
  try {
    res = await fetch(endpointCheck.endpoint, {
      method: payload.method,
      headers: payload.headers,
      body: payload.body as unknown as BodyInit,
    });
  } catch (err) {
    const msg = err instanceof Error ? err.message : 'Web Push network error.';
    return { sent: false, retryable: true, reason: msg };
  }

  if (res.ok) {
    return { sent: true, status: res.status };
  }
  if (res.status === 404 || res.status === 410) {
    if (params.pairId && params.uid) {
      await deactivateWebPushSubscription(env.LOCATION_DB, params.pairId, params.uid);
    }
    return { sent: false, invalidToken: true, status: res.status, reason: 'subscription_gone' };
  }
  return {
    sent: false,
    retryable: res.status === 429 || res.status >= 500,
    status: res.status,
    reason: `Web Push HTTP ${res.status}`,
  };
}

export async function sendBarkNotification(
  env: WebPushEnv,
  config: BarkRelayConfig,
  params: {
    title: string;
    body: string;
    group?: string;
    pingId?: string;
  },
): Promise<ChannelDispatchResult> {
  const deviceKey = config.deviceKey.trim();
  if (!BARK_KEY_REGEX.test(deviceKey)) {
    return { sent: false, invalidToken: true, reason: 'Invalid Bark device key.' };
  }
  const sound = (config.sound ?? '').trim();
  if (sound && !BARK_SOUND_REGEX.test(sound)) {
    return { sent: false, reason: 'Invalid Bark sound name.' };
  }

  const rawBase = (env.BARK_SERVER_URL ?? DEFAULT_BARK_SERVER_URL).trim().replace(/\/+$/, '');
  let barkUrl: URL;
  try {
    barkUrl = new URL(`${rawBase}/${encodeURIComponent(deviceKey)}`);
    if (barkUrl.protocol !== 'https:') {
      return { sent: false, reason: 'BARK_SERVER_URL must use HTTPS.' };
    }
  } catch {
    return { sent: false, reason: 'Invalid BARK_SERVER_URL.' };
  }

  const body: Record<string, unknown> = {
    title: params.title,
    body: params.body,
    group: params.group ?? 'echolink',
  };
  if (sound) body.sound = sound;
  if (config.timeSensitive) body.level = 'timeSensitive';

  let res: Response;
  try {
    res = await fetch(barkUrl.toString(), {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
    });
  } catch (err) {
    const msg = err instanceof Error ? err.message : 'Bark network error.';
    return { sent: false, retryable: true, reason: `Bark request failed: ${msg}` };
  }

  const text = await res.text();
  if (res.status === 400 || res.status === 404) {
    return { sent: false, invalidToken: true, status: res.status, reason: `Bark rejected key (${res.status}).` };
  }
  if (!res.ok) {
    return { sent: false, retryable: res.status >= 500 || res.status === 429, status: res.status, reason: `Bark HTTP ${res.status}: ${text.slice(0, 120)}` };
  }
  try {
    const parsed = JSON.parse(text) as { code?: number; message?: string };
    if (typeof parsed.code === 'number' && parsed.code !== 200) {
      return {
        sent: false,
        invalidToken: parsed.code === 400 || parsed.code === 404,
        status: parsed.code,
        reason: parsed.message ?? `Bark code ${parsed.code}`,
      };
    }
  } catch {
    // Non-JSON 2xx is still accepted.
  }
  return { sent: true, status: res.status };
}

export async function handleWebPushRoute(params: {
  request: Request;
  env: WebPushEnv;
  corsHeaders: Record<string, string>;
}): Promise<Response> {
  const { request, env, corsHeaders } = params;
  const url = new URL(request.url);
  const json = (body: unknown, status = 200) =>
    new Response(JSON.stringify(body), {
      status,
      headers: { 'Content-Type': 'application/json', ...corsHeaders },
    });

  // 1. Public config (never exposes private key)
  if (url.pathname === '/webpush/config' && request.method === 'GET') {
    const enabled = Boolean(env.VAPID_PUBLIC_KEY && env.VAPID_PRIVATE_KEY && env.VAPID_SUBJECT);
    return json({
      enabled,
      vapidPublicKey: env.VAPID_PUBLIC_KEY ?? null,
    });
  }

  // 2. Public subscribe using single-use pairing code
  if (url.pathname === '/webpush/subscribe' && request.method === 'POST') {
    const ip = request.headers.get('CF-Connecting-IP') ?? 'unknown';
    if (isRateLimitedKey(`sub:${ip}`, 15)) {
      return json({ error: 'Too many requests. Try again shortly.' }, 429);
    }
    if (!env.LOCATION_DB) {
      return json({ error: 'D1 LOCATION_DB binding is unavailable.' }, 503);
    }
    let body: { code?: unknown; subscription?: unknown };
    try {
      body = (await request.json()) as { code?: unknown; subscription?: unknown };
    } catch {
      return json({ error: 'Invalid JSON body.' }, 400);
    }
    const code = typeof body.code === 'string' ? body.code.trim().toUpperCase() : '';
    if (!/^[A-Z0-9]{8}$/.test(code)) {
      return json({ error: 'Valid 8-character pairing code is required.' }, 400);
    }
    const sub = body.subscription as Record<string, unknown> | undefined;
    const epCheck = validatePushEndpoint(sub?.endpoint);
    if (!epCheck.ok) {
      return json({ error: epCheck.reason }, 400);
    }
    const keysCheck = validatePushSubscriptionKeys(sub?.keys);
    if (!keysCheck.ok) {
      return json({ error: keysCheck.reason }, 400);
    }

    const nowMs = Date.now();
    const codeHash = await sha256Hex(code);
    const codeRow = await env.LOCATION_DB
      .prepare(
        `SELECT pair_id, uid, expires_at_ms, used_at_ms FROM webpush_pair_codes WHERE code_hash = ? LIMIT 1`,
      )
      .bind(codeHash)
      .first<{ pair_id: string; uid: string; expires_at_ms: number; used_at_ms: number | null }>();

    if (!codeRow || codeRow.used_at_ms !== null || codeRow.expires_at_ms < nowMs) {
      return json({ error: 'Pairing code is invalid or expired.' }, 400);
    }

    // Consume atomically (WHERE used_at_ms IS NULL)
    const consumeRes = await env.LOCATION_DB
      .prepare(
        `UPDATE webpush_pair_codes SET used_at_ms = ? WHERE code_hash = ? AND used_at_ms IS NULL`,
      )
      .bind(nowMs, codeHash)
      .run();
    if ((consumeRes.meta?.changes ?? 0) === 0) {
      return json({ error: 'Pairing code has already been used.' }, 409);
    }

    const manageToken = generateManageToken();
    const manageHash = await sha256Hex(manageToken);
    await env.LOCATION_DB
      .prepare(
        `INSERT INTO webpush_subscriptions (pair_id, uid, endpoint, p256dh, auth, manage_token_hash, active, updated_at_ms)
         VALUES (?, ?, ?, ?, ?, ?, 1, ?)
         ON CONFLICT(pair_id, uid) DO UPDATE SET
           endpoint = excluded.endpoint,
           p256dh = excluded.p256dh,
           auth = excluded.auth,
           manage_token_hash = excluded.manage_token_hash,
           active = 1,
           updated_at_ms = excluded.updated_at_ms`,
      )
      .bind(
        codeRow.pair_id,
        codeRow.uid,
        epCheck.endpoint,
        keysCheck.p256dh,
        keysCheck.auth,
        manageHash,
        nowMs,
      )
      .run();

    return json({ ok: true, manageToken });
  }

  // 3. Manage-token OR Firebase-ID-token routes: /webpush/status, /webpush/test, /webpush/unsubscribe
  if (
    url.pathname === '/webpush/status' ||
    url.pathname === '/webpush/test' ||
    url.pathname === '/webpush/unsubscribe'
  ) {
    if (request.method !== 'POST') {
      return json({ error: 'Method not allowed. Use POST.' }, 405);
    }
    if (!env.LOCATION_DB) {
      return json({ error: 'D1 LOCATION_DB binding is unavailable.' }, 503);
    }
    const bearer = extractBearerToken(request);
    if (!bearer) {
      return json({ error: 'Missing Bearer token.' }, 401);
    }

    let subRow: {
      pair_id: string;
      uid: string;
      endpoint: string;
      p256dh: string;
      auth: string;
      active: number;
      updated_at_ms: number;
    } | null = null;

    // First try manageToken lookup (64 hex chars)
    if (/^[a-f0-9]{64}$/i.test(bearer)) {
      const manageHash = await sha256Hex(bearer);
      subRow = await env.LOCATION_DB
        .prepare(
          `SELECT pair_id, uid, endpoint, p256dh, auth, active, updated_at_ms
           FROM webpush_subscriptions WHERE manage_token_hash = ? LIMIT 1`,
        )
        .bind(manageHash)
        .first();
    } else {
      let uid: string;
      try {
        uid = await verifyFirebaseIdToken(bearer, env.FIREBASE_PROJECT_ID);
      } catch {
        return json({ error: 'Unauthorized.' }, 401);
      }
      let body: { pairId?: unknown } = {};
      try {
        body = (await request.json()) as { pairId?: unknown };
      } catch {
        body = {};
      }
      const pairId = typeof body.pairId === 'string' ? body.pairId : '';
      if (!pairId) {
        return json({ error: 'pairId is required.' }, 400);
      }
      subRow = await env.LOCATION_DB
        .prepare(
          `SELECT pair_id, uid, endpoint, p256dh, auth, active, updated_at_ms
           FROM webpush_subscriptions WHERE pair_id = ? AND uid = ? LIMIT 1`,
        )
        .bind(pairId, uid)
        .first();
    }

    if (!subRow) {
      if (url.pathname === '/webpush/status') {
        return json({ enabled: false });
      }
      return json({ error: 'No Web Push subscription found.' }, 404);
    }

    if (url.pathname === '/webpush/status') {
      return json({
        enabled: subRow.active === 1,
        updatedAtMs: subRow.updated_at_ms,
      });
    }

    if (url.pathname === '/webpush/unsubscribe') {
      await deactivateWebPushSubscription(env.LOCATION_DB, subRow.pair_id, subRow.uid);
      return json({ ok: true, enabled: false });
    }

    // /webpush/test
    if (isRateLimitedKey(`test:${subRow.pair_id}:${subRow.uid}`, 6)) {
      return json({ error: 'Wait before sending another test alert.' }, 429);
    }
    const res = await sendWebPushNotification(
      env,
      { endpoint: subRow.endpoint, p256dh: subRow.p256dh, auth: subRow.auth },
      {
        title: 'EchoLink',
        body: 'Web Push connected',
        tag: `test_${Date.now()}`,
        navigateUrl: `${url.origin}/push/`,
        ttlSeconds: 300,
        pairId: subRow.pair_id,
        uid: subRow.uid,
      },
    );
    return json(res, res.sent ? 200 : res.invalidToken ? 410 : 502);
  }

  // 4. Firebase-authenticated routes: /webpush/pair-code, /webpush/my-status, /bark/test
  const idToken = extractBearerToken(request);
  if (!idToken) {
    return json({ error: 'Missing Firebase Bearer token.' }, 401);
  }
  let uid: string;
  try {
    uid = await verifyFirebaseIdToken(idToken, env.FIREBASE_PROJECT_ID);
  } catch (err) {
    const msg = err instanceof Error ? err.message : 'Invalid token';
    return json({ error: `Unauthorized: ${msg}` }, 401);
  }

  if (url.pathname === '/webpush/pair-code' && request.method === 'POST') {
    if (!env.LOCATION_DB) {
      return json({ error: 'D1 LOCATION_DB binding is unavailable.' }, 503);
    }
    if (isRateLimitedKey(`paircode:${uid}`, 10)) {
      return json({ error: 'Too many pairing code requests.' }, 429);
    }
    let body: { pairId?: unknown };
    try {
      body = (await request.json()) as { pairId?: unknown };
    } catch {
      return json({ error: 'Invalid JSON body.' }, 400);
    }
    const pairId = typeof body.pairId === 'string' ? body.pairId : '';
    if (!pairId) {
      return json({ error: 'pairId is required.' }, 400);
    }
    try {
      await verifyFirestorePairMembership({
        projectId: env.FIREBASE_PROJECT_ID,
        pairId,
        uid,
        idToken,
        cacheTtlSeconds: 0,
      });
    } catch (err) {
      const msg = err instanceof Error ? err.message : 'Forbidden';
      const status = err instanceof FirestoreAuthError ? err.status : 503;
      return json({ error: msg }, status);
    }

    const code = generateRandomCode(8);
    const codeHash = await sha256Hex(code);
    const expiresAtMs = Date.now() + PAIR_CODE_TTL_MS;
    await env.LOCATION_DB
      .prepare(
        `INSERT INTO webpush_pair_codes (code_hash, pair_id, uid, expires_at_ms, used_at_ms)
         VALUES (?, ?, ?, ?, NULL)`,
      )
      .bind(codeHash, pairId, uid, expiresAtMs)
      .run();

    return json({
      code,
      expiresAt: new Date(expiresAtMs).toISOString(),
      setupUrl: `${url.origin}/push/?code=${code}`,
    });
  }

  if (url.pathname === '/webpush/my-status' && request.method === 'GET') {
    const pairId = url.searchParams.get('pairId') ?? '';
    if (!pairId) {
      return json({ error: 'pairId query parameter is required.' }, 400);
    }
    const sub = await getActiveWebPushSubscription(env.LOCATION_DB, pairId, uid);
    return json({
      webPush: sub
        ? { enabled: true, updatedAt: new Date(sub.updatedAtMs).toISOString() }
        : { enabled: false, updatedAt: null },
    });
  }

  if (url.pathname === '/bark/test' && request.method === 'POST') {
    if (isRateLimitedKey(`barktest:${uid}`, 6)) {
      return json({ error: 'Wait before sending another test alert.' }, 429);
    }
    let body: { deviceKey?: unknown; sound?: unknown; timeSensitive?: unknown };
    try {
      body = (await request.json()) as {
        deviceKey?: unknown;
        sound?: unknown;
        timeSensitive?: unknown;
      };
    } catch {
      return json({ error: 'Invalid JSON body.' }, 400);
    }
    const cfg = validateBarkConfig({
      enabled: true,
      deviceKey: body.deviceKey,
      sound: body.sound,
      timeSensitive: body.timeSensitive,
    });
    if (!cfg) {
      return json({ error: 'Invalid Bark device key or sound.' }, 400);
    }
    const res = await sendBarkNotification(env, cfg, {
      title: 'EchoLink',
      body: 'Bark relay connected',
      group: 'echolink',
    });
    return json(res, res.sent ? 200 : res.invalidToken ? 400 : 502);
  }

  return json({ error: 'Not found' }, 404);
}
