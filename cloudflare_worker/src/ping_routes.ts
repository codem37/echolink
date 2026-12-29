/**
 * POST /ping — Sends a data-only Android FCM HTTP v1 wake-up message
 * after verifying the caller's Firebase ID token, active pair membership,
 * target tone preference, and a recent Firestore ping document (<= 30s).
 */

import { FirestoreAuthError, verifyFirestorePairMembership } from './auth';
import {
  getActiveWebPushSubscription,
  sendBarkNotification,
  sendWebPushNotification,
  validateBarkConfig,
  type BarkRelayConfig,
  type ChannelDispatchResult,
} from './webpush_routes';

export interface PingEnv {
  FIREBASE_PROJECT_ID: string;
  FIREBASE_SERVICE_ACCOUNT_JSON?: string;
  TURN_QUOTA?: DurableObjectNamespace;
  LOCATION_DB?: D1Database;
  PING_TTL_SECONDS?: string;
  BARK_SERVER_URL?: string;
  VAPID_PUBLIC_KEY?: string;
  VAPID_PRIVATE_KEY?: string;
  VAPID_SUBJECT?: string;
}

interface ServiceAccountJson {
  client_email: string;
  private_key: string;
  token_uri?: string;
}

const pingRateLimitMap = new Map<string, number>();
const sentPingIdMemory = new Set<string>();
const PING_MIN_INTERVAL_MS = 5000;
const DEFAULT_PING_TTL_SECONDS = 2419200; // 28 days (FCM Android max)
const MIN_PING_TTL_SECONDS = 60;
const MAX_PING_TTL_SECONDS = 2419200;
const BARK_KEY_REGEX = /^[A-Za-z0-9_-]{8,64}$/;
const BARK_SOUND_REGEX = /^[A-Za-z0-9_.-]{1,64}$/;
const DEFAULT_BARK_SERVER_URL = 'https://api.day.app';

export function getPingTtlSeconds(env: PingEnv): number {
  const raw = env.PING_TTL_SECONDS;
  if (!raw) return DEFAULT_PING_TTL_SECONDS;
  const parsed = Number.parseInt(raw, 10);
  if (!Number.isFinite(parsed)) return DEFAULT_PING_TTL_SECONDS;
  return Math.min(MAX_PING_TTL_SECONDS, Math.max(MIN_PING_TTL_SECONDS, parsed));
}

let cachedFcmAccessToken: { token: string; expiresAtMs: number } | null = null;

export async function handlePingRoute(params: {
  request: Request;
  env: PingEnv;
  uid: string;
  idToken: string;
  corsHeaders: Record<string, string>;
}): Promise<Response> {
  const { request, env, uid, idToken, corsHeaders } = params;
  const json = (body: unknown, status = 200) =>
    new Response(JSON.stringify(body), {
      status,
      headers: { 'Content-Type': 'application/json', ...corsHeaders },
    });

  if (request.method !== 'POST') {
    return json({ error: 'Method not allowed. Use POST.' }, 405);
  }

  let body: { pairId?: unknown; targetUid?: unknown; pingId?: unknown };
  try {
    body = (await request.json()) as {
      pairId?: unknown;
      targetUid?: unknown;
      pingId?: unknown;
    };
  } catch {
    return json({ error: 'Invalid JSON request body.' }, 400);
  }

  const pairId = typeof body.pairId === 'string' ? body.pairId : '';
  const targetUid = typeof body.targetUid === 'string' ? body.targetUid : '';
  const pingId = typeof body.pingId === 'string' ? body.pingId : '';
  if (!pairId || !targetUid || !pingId) {
    return json({ error: 'pairId, targetUid, and pingId are required.' }, 400);
  }

  let pair;
  try {
    pair = await verifyFirestorePairMembership({
      projectId: env.FIREBASE_PROJECT_ID,
      pairId,
      uid,
      idToken,
      cacheTtlSeconds: 0,
    });
  } catch (err) {
    const msg = err instanceof Error ? err.message : 'Authorization failed';
    const status = err instanceof FirestoreAuthError ? err.status : 503;
    return json({ error: msg }, status);
  }

  if (targetUid === uid || (targetUid !== pair.transmitterUid && targetUid !== pair.listenerUid)) {
    return json({ error: 'Forbidden: invalid targetUid for this pair.' }, 403);
  }

  // Verify target allows partner tones
  const prefDoc = await fetchFirestoreDoc(
    env.FIREBASE_PROJECT_ID,
    `pairs/${encodeURIComponent(pairId)}/pingPrefs/${encodeURIComponent(targetUid)}`,
    idToken,
  );
  if (!prefDoc.ok) {
    return json({ error: prefDoc.error }, prefDoc.status);
  }
  const allowTones = prefDoc.fields?.allowPartnerTones?.booleanValue === true;
  if (!allowTones) {
    return json({ error: 'Partner has disabled tones.' }, 403);
  }

  // Verify a recent ping from caller exists in Firestore (<= 30s old)
  const pingDoc = await fetchFirestoreDoc(
    env.FIREBASE_PROJECT_ID,
    `pairs/${encodeURIComponent(pairId)}/pings/${encodeURIComponent(targetUid)}`,
    idToken,
  );
  if (!pingDoc.ok) {
    return json({ error: pingDoc.error }, pingDoc.status);
  }
  const now = Date.now();
  const senderUid = pingDoc.fields?.senderUid?.stringValue ?? '';
  const storedPingId = pingDoc.fields?.pingId?.stringValue ?? '';
  const sentAtIso = pingDoc.fields?.sentAt?.timestampValue ?? '';
  const sentAtMs = Date.parse(sentAtIso);
  if (
    senderUid !== uid ||
    storedPingId !== pingId ||
    !Number.isFinite(sentAtMs) ||
    Math.abs(now - sentAtMs) > 30_000
  ) {
    return json({ error: 'No recent matching ping found for caller.' }, 403);
  }

  // Enforce at-most-once delivery & 5s rate limit persistently via Durable Object (or fallback map in tests)
  if (env.TURN_QUOTA) {
    const id = env.TURN_QUOTA.idFromName('global-turn-quota');
    const stub = env.TURN_QUOTA.get(id);
    const claimRes = await stub.fetch('https://quota/ping-claim', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ uid, pingId }),
    });
    if (claimRes.status === 429) {
      return json({ error: 'Wait at least 5 seconds between tones.' }, 429);
    }
    if (claimRes.status === 409) {
      return json({ sent: false, duplicate: true, reason: 'Ping already sent.' }, 200);
    }
    if (!claimRes.ok) {
      return json({ error: 'Failed to claim ping delivery.' }, 503);
    }
  } else {
    const lastPingMs = pingRateLimitMap.get(uid) ?? 0;
    if (now - lastPingMs < PING_MIN_INTERVAL_MS) {
      return json({ error: 'Wait at least 5 seconds between tones.' }, 429);
    }
    if (sentPingIdMemory.has(pingId)) {
      return json({ sent: false, duplicate: true, reason: 'Ping already sent.' }, 200);
    }
    sentPingIdMemory.add(pingId);
    pingRateLimitMap.set(uid, now);
  }

  // Fetch target push channels in parallel (native FCM pushTokens, pushRelays Bark, D1 Web Push)
  const [tokenDoc, relayDoc, webPushSub] = await Promise.all([
    fetchFirestoreDoc(
      env.FIREBASE_PROJECT_ID,
      `pairs/${encodeURIComponent(pairId)}/pushTokens/${encodeURIComponent(targetUid)}`,
      idToken,
    ),
    fetchFirestoreDoc(
      env.FIREBASE_PROJECT_ID,
      `pairs/${encodeURIComponent(pairId)}/pushRelays/${encodeURIComponent(targetUid)}`,
      idToken,
    ),
    getActiveWebPushSubscription(env.LOCATION_DB, pairId, targetUid),
  ]);

  const fcmToken = tokenDoc.ok ? (tokenDoc.fields?.token?.stringValue ?? '') : '';
  const tokenPlatform = tokenDoc.ok ? (tokenDoc.fields?.platform?.stringValue ?? '') : '';
  const hasNativeFcm = Boolean(
    fcmToken && (tokenPlatform === 'android' || tokenPlatform === 'ios'),
  );

  let barkConfig: BarkRelayConfig | null = null;
  if (relayDoc.ok && relayDoc.fields?.bark?.mapValue?.fields) {
    const bf = relayDoc.fields.bark.mapValue.fields;
    barkConfig = validateBarkConfig({
      enabled: bf.enabled?.booleanValue === true,
      deviceKey: bf.deviceKey?.stringValue ?? '',
      sound: bf.sound?.stringValue ?? '',
      timeSensitive: bf.timeSensitive?.booleanValue === true,
    });
  } else if (tokenPlatform === 'ios_bark' && fcmToken) {
    barkConfig = validateBarkConfig({
      enabled: true,
      deviceKey: fcmToken,
      sound: tokenDoc.ok ? (tokenDoc.fields?.sound?.stringValue ?? '') : '',
    });
    if (!barkConfig) {
      return json({ error: 'Invalid Bark device key.' }, 400);
    }
  }

  if (!hasNativeFcm && !webPushSub && !barkConfig) {
    return json({ sent: false, reason: 'Target has no registered push channel.' }, 200);
  }

  const ttlSeconds = getPingTtlSeconds(env);
  const channels: Record<string, ChannelDispatchResult & { platform?: string }> = {};
  const tasks: Array<Promise<void>> = [];

  if (hasNativeFcm) {
    tasks.push(
      sendFcmNotification({
        env,
        fcmToken,
        platform: tokenPlatform,
        pairId,
        pingId,
        senderUid: uid,
        sentAtMs,
        ttlSeconds,
      }).then((res) => {
        channels.fcm = { ...res, platform: tokenPlatform };
      }),
    );
  }

  if (webPushSub) {
    const origin = new URL(request.url).origin;
    tasks.push(
      sendWebPushNotification(env, webPushSub, {
        title: 'EchoLink',
        body: 'Partner tone',
        tag: pingId,
        navigateUrl: `${origin}/push/`,
        ttlSeconds,
        pairId,
        uid: targetUid,
      }).then((res) => {
        channels.webPush = res;
      }),
    );
  }

  if (barkConfig) {
    tasks.push(
      sendBarkNotification(env, barkConfig, {
        title: 'EchoLink',
        body: 'Partner tone',
        group: 'echolink',
        pingId,
      }).then((res) => {
        channels.bark = res;
      }),
    );
  }

  await Promise.allSettled(tasks);

  const attempted = Object.values(channels);
  const anySent = attempted.some((c) => c.sent);
  const anyInvalid = attempted.some((c) => c.invalidToken);
  const primaryPlatform = hasNativeFcm
    ? tokenPlatform
    : webPushSub
      ? 'ios_webpush'
      : 'ios_bark';

  if (anySent) {
    return json({ sent: true, pingId, platform: primaryPlatform, channels }, 200);
  }
  if (anyInvalid) {
    const firstReason =
      attempted.find((c) => c.invalidToken)?.reason ??
      'Target push channel is invalid or expired.';
    return json(
      {
        sent: false,
        invalidToken: true,
        platform: primaryPlatform,
        reason: firstReason,
        channels,
      },
      200,
    );
  }

  const missingSecretOnly =
    hasNativeFcm && !webPushSub && !barkConfig && !env.FIREBASE_SERVICE_ACCOUNT_JSON;
  const firstError =
    attempted.find((c) => c.reason)?.reason ?? 'All push channels failed.';
  return json(
    {
      error: firstError,
      sent: false,
      platform: primaryPlatform,
      channels,
    },
    missingSecretOnly ? 503 : 502,
  );
}

async function sendFcmNotification(params: {
  env: PingEnv;
  fcmToken: string;
  platform: string;
  pairId: string;
  pingId: string;
  senderUid: string;
  sentAtMs: number;
  ttlSeconds: number;
}): Promise<ChannelDispatchResult> {
  const { env, fcmToken, platform, pairId, pingId, senderUid, sentAtMs, ttlSeconds } = params;
  if (!env.FIREBASE_SERVICE_ACCOUNT_JSON) {
    return { sent: false, reason: 'FIREBASE_SERVICE_ACCOUNT_JSON secret is not configured.' };
  }

  let accessToken: string;
  try {
    accessToken = await getFcmAccessToken(env.FIREBASE_SERVICE_ACCOUNT_JSON);
  } catch (err) {
    const msg = err instanceof Error ? err.message : 'Failed to obtain FCM access token.';
    return { sent: false, retryable: false, reason: `FCM OAuth failed: ${msg}` };
  }

  const fcmUrl = `https://fcm.googleapis.com/v1/projects/${encodeURIComponent(env.FIREBASE_PROJECT_ID)}/messages:send`;
  const dataPayload = {
    type: 'partner_ping',
    pairId,
    pingId,
    senderUid,
    sentAtMs: String(sentAtMs),
  };
  const apnsExpiration = Math.floor(Date.now() / 1000) + ttlSeconds;
  const fcmMessage: Record<string, unknown> = {
    token: fcmToken,
    notification: {
      title: 'EchoLink',
      body: 'Partner tone',
    },
    data: dataPayload,
  };
  if (platform === 'android') {
    fcmMessage.android = {
      priority: 'HIGH',
      ttl: `${ttlSeconds}s`,
      notification: {
        channel_id: 'echolink_partner_tone_v2',
        sound: 'echolink_tone',
        tag: pingId,
      },
    };
  } else {
    fcmMessage.apns = {
      headers: {
        'apns-push-type': 'alert',
        'apns-priority': '10',
        'apns-collapse-id': pingId,
        'apns-expiration': String(apnsExpiration),
      },
      payload: {
        aps: {
          sound: 'echolink_tone.wav',
        },
      },
    };
  }

  let fcmRes: Response;
  try {
    fcmRes = await fetch(fcmUrl, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${accessToken}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        message: fcmMessage,
      }),
    });
  } catch (err) {
    const msg = err instanceof Error ? err.message : 'FCM network error.';
    return { sent: false, retryable: true, reason: `FCM request failed: ${msg}` };
  }

  if (!fcmRes.ok) {
    const errText = await fcmRes.text();
    const isInvalidToken =
      fcmRes.status === 404 ||
      errText.includes('UNREGISTERED') ||
      (fcmRes.status === 400 && errText.includes('INVALID_ARGUMENT'));
    if (isInvalidToken) {
      return {
        sent: false,
        invalidToken: true,
        status: fcmRes.status,
        reason: `Target ${platform} push token is invalid or unregistered (${fcmRes.status}); cannot delete with current permissions.`,
      };
    }
    return {
      sent: false,
      retryable: fcmRes.status >= 500 || fcmRes.status === 429,
      status: fcmRes.status,
      reason: `FCM send failed (${fcmRes.status}): ${errText.slice(0, 160)}`,
    };
  }

  return { sent: true, status: fcmRes.status };
}

interface FirestoreFieldValue {
  stringValue?: string;
  booleanValue?: boolean;
  timestampValue?: string;
  mapValue?: { fields?: Record<string, FirestoreFieldValue> };
}

async function fetchFirestoreDoc(
  projectId: string,
  docPath: string,
  idToken: string,
): Promise<
  | { ok: true; fields: Record<string, FirestoreFieldValue> }
  | { ok: false; status: number; error: string }
> {
  const url = `https://firestore.googleapis.com/v1/projects/${encodeURIComponent(projectId)}/databases/(default)/documents/${docPath}`;
  let res: Response;
  try {
    res = await fetch(url, {
      method: 'GET',
      headers: { Authorization: `Bearer ${idToken}` },
    });
  } catch {
    return { ok: false, status: 503, error: 'Firestore temporarily unavailable.' };
  }
  if (res.status === 403 || res.status === 404) {
    return { ok: false, status: 403, error: 'Forbidden or document not found.' };
  }
  if (!res.ok) {
    return { ok: false, status: 503, error: `Firestore error (HTTP ${res.status}).` };
  }
  const doc = (await res.json()) as {
    fields?: Record<string, FirestoreFieldValue>;
  };
  return { ok: true, fields: doc.fields ?? {} };
}

async function getFcmAccessToken(serviceAccountRaw: string): Promise<string> {
  const now = Date.now();
  if (cachedFcmAccessToken && cachedFcmAccessToken.expiresAtMs - 60_000 > now) {
    return cachedFcmAccessToken.token;
  }

  const sa = JSON.parse(serviceAccountRaw) as ServiceAccountJson;
  const iat = Math.floor(now / 1000);
  const exp = iat + 3600;
  const tokenUri = sa.token_uri ?? 'https://oauth2.googleapis.com/token';

  const headerB64 = toBase64Url(JSON.stringify({ alg: 'RS256', typ: 'JWT' }));
  const claimB64 = toBase64Url(
    JSON.stringify({
      iss: sa.client_email,
      scope: 'https://www.googleapis.com/auth/firebase.messaging',
      aud: tokenUri,
      iat,
      exp,
    }),
  );
  const unsignedJwt = `${headerB64}.${claimB64}`;
  const key = await importPkcs8PrivateKey(sa.private_key);
  const sigBuf = await crypto.subtle.sign(
    'RSASSA-PKCS1-v1_5',
    key,
    new TextEncoder().encode(unsignedJwt),
  );
  const jwt = `${unsignedJwt}.${bytesToBase64Url(new Uint8Array(sigBuf))}`;

  const tokenRes = await fetch(tokenUri, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({
      grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
      assertion: jwt,
    }),
  });
  if (!tokenRes.ok) {
    throw new Error(`OAuth token exchange failed (HTTP ${tokenRes.status})`);
  }
  const tokenData = (await tokenRes.json()) as { access_token: string; expires_in?: number };
  cachedFcmAccessToken = {
    token: tokenData.access_token,
    expiresAtMs: now + (tokenData.expires_in ?? 3600) * 1000,
  };
  return tokenData.access_token;
}

async function importPkcs8PrivateKey(pem: string): Promise<CryptoKey> {
  const cleaned = pem
    .replace(/-----BEGIN PRIVATE KEY-----/g, '')
    .replace(/-----END PRIVATE KEY-----/g, '')
    .replace(/\s+/g, '');
  const binStr = atob(cleaned);
  const bytes = new Uint8Array(binStr.length);
  for (let i = 0; i < binStr.length; i++) {
    bytes[i] = binStr.charCodeAt(i);
  }
  return crypto.subtle.importKey(
    'pkcs8',
    bytes.buffer,
    { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' },
    false,
    ['sign'],
  );
}

function toBase64Url(str: string): string {
  return bytesToBase64Url(new TextEncoder().encode(str));
}

function bytesToBase64Url(bytes: Uint8Array): string {
  let bin = '';
  for (const b of bytes) {
    bin += String.fromCharCode(b);
  }
  return btoa(bin).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}
