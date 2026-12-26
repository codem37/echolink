/**
 * Shared Firebase ID Token verification & Firestore REST pair authorization.
 *
 * Uses Google's public JWKS (cached according to Cache-Control headers) and
 * forwards the caller's own Bearer token to Firestore REST API so existing
 * Firestore Security Rules enforce pair membership without any service-account
 * private key.
 */

interface JwtHeader {
  alg?: string;
  kid?: string;
}

interface FirebaseJwtPayload {
  aud?: string;
  iss?: string;
  sub?: string;
  exp?: number;
  iat?: number;
}

interface JwkResponse {
  keys: Array<JsonWebKey & { kid?: string }>;
}

export interface AuthorizedPair {
  pairId: string;
  transmitterUid: string;
  listenerUid: string;
  status: string;
}

const GOOGLE_JWKS_URL =
  'https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com';

const pairAuthCache = new Map<
  string,
  { pair: AuthorizedPair; expiresAtMs: number }
>();

export function invalidatePairAuthCache(pairId: string): void {
  for (const key of pairAuthCache.keys()) {
    if (key.startsWith(`${pairId}:`)) {
      pairAuthCache.delete(key);
    }
  }
}

export function extractBearerToken(request: Request): string {
  const authHeader = request.headers.get('Authorization') ?? '';
  return authHeader.startsWith('Bearer ')
    ? authHeader.slice('Bearer '.length).trim()
    : '';
}

export async function verifyFirebaseIdToken(
  token: string,
  projectId: string,
): Promise<string> {
  const parts = token.split('.');
  if (parts.length !== 3) {
    throw new Error('Malformed JWT');
  }
  const [encodedHeader, encodedPayload, encodedSig] = parts;

  const header = JSON.parse(decodeBase64UrlToString(encodedHeader)) as JwtHeader;
  const payload = JSON.parse(
    decodeBase64UrlToString(encodedPayload),
  ) as FirebaseJwtPayload;

  if (header.alg !== 'RS256' || !header.kid) {
    throw new Error('Unsupported JWT algorithm or missing kid');
  }

  const nowSeconds = Math.floor(Date.now() / 1000);
  if (payload.aud !== projectId) {
    throw new Error('Token audience mismatch');
  }
  if (payload.iss !== `https://securetoken.google.com/${projectId}`) {
    throw new Error('Token issuer mismatch');
  }
  if (!payload.sub || typeof payload.sub !== 'string') {
    throw new Error('Missing subject UID');
  }
  if (!payload.exp || payload.exp <= nowSeconds) {
    throw new Error('Token expired');
  }
  if (payload.iat && payload.iat > nowSeconds + 300) {
    throw new Error('Token issued in the future');
  }

  const jwk = await fetchGoogleJwk(header.kid);
  if (!jwk) {
    throw new Error('Signing key not found');
  }

  const key = await crypto.subtle.importKey(
    'jwk',
    jwk,
    { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' },
    false,
    ['verify'],
  );

  const signingInput = new TextEncoder().encode(
    `${encodedHeader}.${encodedPayload}`,
  );
  const signature = decodeBase64UrlToBytes(encodedSig);
  const valid = await crypto.subtle.verify(
    'RSASSA-PKCS1-v1_5',
    key,
    signature,
    signingInput,
  );
  if (!valid) {
    throw new Error('Invalid JWT signature');
  }

  return payload.sub;
}

/**
 * Verifies that [uid] belongs to active pair [pairId] using Firestore REST API
 * with the caller's own Firebase ID token (respecting Firestore Security Rules).
 */
export class FirestoreAuthError extends Error {
  constructor(
    message: string,
    public readonly status: 403 | 503,
  ) {
    super(message);
    this.name = 'FirestoreAuthError';
  }
}

export async function verifyFirestorePairMembership(params: {
  projectId: string;
  pairId: string;
  uid: string;
  idToken: string;
  cacheTtlSeconds?: number;
}): Promise<AuthorizedPair> {
  const { projectId, pairId, uid, idToken, cacheTtlSeconds = 30 } = params;
  if (!pairId || !/^[A-Za-z0-9_-]{3,128}$/.test(pairId)) {
    throw new FirestoreAuthError('Invalid pairId', 403);
  }

  const cacheKey = `${pairId}:${uid}`;
  const cached = pairAuthCache.get(cacheKey);
  if (cached && Date.now() < cached.expiresAtMs) {
    return cached.pair;
  }

  const url =
    `https://firestore.googleapis.com/v1/projects/${encodeURIComponent(projectId)}` +
    `/databases/(default)/documents/pairs/${encodeURIComponent(pairId)}`;

  let res: Response;
  try {
    res = await fetch(url, {
      method: 'GET',
      headers: {
        Authorization: `Bearer ${idToken}`,
      },
    });
  } catch {
    throw new FirestoreAuthError('Firestore authorization check temporarily unavailable', 503);
  }

  if (res.status === 403 || res.status === 404) {
    throw new FirestoreAuthError('Forbidden: pair not found or caller is not a pair member', 403);
  }
  if (!res.ok) {
    throw new FirestoreAuthError(`Firestore authorization check failed (HTTP ${res.status})`, 503);
  }

  const doc = (await res.json()) as {
    fields?: {
      status?: { stringValue?: string };
      transmitterUid?: { stringValue?: string };
      listenerUid?: { stringValue?: string };
      memberUids?: { arrayValue?: { values?: Array<{ stringValue?: string }> } };
    };
  };

  const fields = doc.fields ?? {};
  const status = fields.status?.stringValue ?? '';
  const transmitterUid = fields.transmitterUid?.stringValue ?? '';
  const listenerUid = fields.listenerUid?.stringValue ?? '';
  const memberUids = (fields.memberUids?.arrayValue?.values ?? [])
    .map((v) => v.stringValue ?? '')
    .filter((s) => s.length > 0);

  if (status !== 'active') {
    throw new FirestoreAuthError('Forbidden: pair is not active', 403);
  }
  if (memberUids.length !== 2 || !memberUids.includes(uid)) {
    throw new FirestoreAuthError('Forbidden: caller is not an authorized member of this pair', 403);
  }
  if (!transmitterUid || !listenerUid || transmitterUid === listenerUid) {
    throw new FirestoreAuthError('Forbidden: invalid pair role configuration', 403);
  }

  const pair = { pairId, transmitterUid, listenerUid, status };
  if (cacheTtlSeconds > 0) {
    pairAuthCache.set(cacheKey, {
      pair,
      expiresAtMs: Date.now() + cacheTtlSeconds * 1000,
    });
  }
  return pair;
}

async function fetchGoogleJwk(
  kid: string,
): Promise<(JsonWebKey & { kid?: string }) | undefined> {
  const cache = caches.default;
  const cacheReq = new Request(GOOGLE_JWKS_URL);
  let res = await cache.match(cacheReq);
  if (!res) {
    res = await fetch(GOOGLE_JWKS_URL);
    if (!res.ok) {
      throw new Error('Unable to fetch Firebase public keys');
    }
    // Preserve Google's Cache-Control header in Workers Cache API.
    await cache.put(cacheReq, res.clone());
  }
  const jwks = (await res.json()) as JwkResponse;
  return jwks.keys.find((k) => k.kid === kid);
}

function decodeBase64UrlToString(input: string): string {
  return new TextDecoder().decode(decodeBase64UrlToBytes(input));
}

function decodeBase64UrlToBytes(input: string): Uint8Array {
  const base64 = input.replace(/-/g, '+').replace(/_/g, '/');
  const padded = base64 + '='.repeat((4 - (base64.length % 4)) % 4);
  const binary = atob(padded);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes;
}
