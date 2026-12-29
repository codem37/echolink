/**
 * EchoLink Cloudflare Worker — TURN Data Limiter, Analytics Sync & Credential Issuer
 *
 * Endpoints:
 *   GET  /turn-status       -> Authenticated monthly TURN quota status
 *   POST /turn-credentials  -> Atomic quota check + short-lived Cloudflare TURN credentials
 */

import { extractBearerToken, verifyFirebaseIdToken } from './auth';
import {
  cleanupExpiredLocations,
  getAccountD1QuotaSnapshot,
} from './d1_repository';
import { getD1QuotaConfig, handleLocationRoute } from './location_routes';
import { handlePingRoute } from './ping_routes';
import { handleWebPushRoute } from './webpush_routes';
import {
  evaluateQuotaStatus,
  getMonthKeyUtc,
  getMonthStartUtcIso,
  type QuotaThresholds,
  type TurnQuotaStatus,
  type TurnUsageSnapshot,
} from './quota';

export interface Env {
  TURN_QUOTA: DurableObjectNamespace;
  LOCATION_DB: D1Database;
  TURN_KEY_ID: string;
  TURN_KEY_API_TOKEN: string;
  CLOUDFLARE_ACCOUNT_ID: string;
  CLOUDFLARE_ANALYTICS_API_TOKEN: string;
  FIREBASE_PROJECT_ID: string;
  FIREBASE_SERVICE_ACCOUNT_JSON?: string;
  MONTHLY_LIMIT_GB?: string;
  WARNING_GB?: string;
  CRITICAL_GB?: string;
  TURN_CREDENTIAL_TTL_SECONDS?: string;
  ANALYTICS_SYNC_INTERVAL_MINUTES?: string;
  ANALYTICS_STALE_MAX_MINUTES?: string;
  D1_DAILY_WRITE_LIMIT?: string;
  D1_DAILY_READ_LIMIT?: string;
  D1_STORAGE_LIMIT_BYTES?: string;
  D1_WARNING_PCT?: string;
  D1_CRITICAL_PCT?: string;
  D1_STOP_HISTORY_PCT?: string;
  LOCATION_RETENTION_DAYS?: string;
  D1_RETENTION_BATCH_SIZE?: string;
  D1_RETENTION_MAX_BATCHES?: string;
  PAIR_AUTH_CACHE_SECONDS?: string;
  PING_TTL_SECONDS?: string;
  BARK_SERVER_URL?: string;
  VAPID_PUBLIC_KEY?: string;
  VAPID_PRIVATE_KEY?: string;
  VAPID_SUBJECT?: string;
  ASSETS?: Fetcher;
}

interface IssuedCredentialRecord {
  username: string;
  expiresAtMs: number;
}

interface StoredQuotaState {
  monthKey: string;
  relayEnabled: boolean;
  usage: TurnUsageSnapshot;
  issuedCredentials: IssuedCredentialRecord[];
}

const RATE_LIMIT_WINDOW_MS = 5 * 60 * 1000;
const RATE_LIMIT_MAX_REQUESTS = 15;
const userRequestTimestamps = new Map<string, number[]>();

function getThresholds(env: Env): QuotaThresholds {
  const monthlyLimitGB = Number.parseFloat(env.MONTHLY_LIMIT_GB ?? '800') || 800;
  const warningGB = Number.parseFloat(env.WARNING_GB ?? '700') || 700;
  const criticalGB = Number.parseFloat(env.CRITICAL_GB ?? '760') || 760;
  return { monthlyLimitGB, warningGB, criticalGB };
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    if (request.method === 'OPTIONS') {
      return new Response(null, { status: 204, headers: corsHeaders() });
    }

    const url = new URL(request.url);
    const isTurnRoute =
      url.pathname === '/turn-status' || url.pathname === '/turn-credentials';
    const isLocationRoute = url.pathname.startsWith('/location/');
    const isPingRoute = url.pathname === '/ping';
    const isWebPushOrBarkRoute =
      url.pathname.startsWith('/webpush/') || url.pathname === '/bark/test';

    if (isWebPushOrBarkRoute) {
      return handleWebPushRoute({
        request,
        env,
        corsHeaders: corsHeaders(),
      });
    }

    if (!isTurnRoute && !isLocationRoute && !isPingRoute) {
      if (env.ASSETS) {
        return env.ASSETS.fetch(request);
      }
      return jsonResponse({ error: 'Not found' }, 404);
    }

    if (url.pathname === '/turn-status' && request.method !== 'GET') {
      return jsonResponse({ error: 'Method not allowed. Use GET.' }, 405);
    }
    if (url.pathname === '/turn-credentials' && request.method !== 'POST') {
      return jsonResponse({ error: 'Method not allowed. Use POST.' }, 405);
    }

    const token = extractBearerToken(request);
    if (!token) {
      return jsonResponse({ error: 'Missing Firebase Bearer token.' }, 401);
    }

    let uid: string;
    try {
      uid = await verifyFirebaseIdToken(token, env.FIREBASE_PROJECT_ID);
    } catch (err) {
      const message = err instanceof Error ? err.message : 'Invalid token';
      return jsonResponse({ error: `Unauthorized: ${message}` }, 401);
    }

    if (isLocationRoute) {
      return handleLocationRoute({
        request,
        env,
        uid,
        idToken: token,
        corsHeaders: corsHeaders(),
      });
    }

    if (isPingRoute) {
      return handlePingRoute({
        request,
        env,
        uid,
        idToken: token,
        corsHeaders: corsHeaders(),
      });
    }

    if (isRateLimited(uid)) {
      return jsonResponse(
        { error: 'Rate limit exceeded. Try again in a few minutes.' },
        429,
        { 'Retry-After': '60' },
      );
    }

    const id = env.TURN_QUOTA.idFromName('global-turn-quota');
    const stub = env.TURN_QUOTA.get(id);
    const doUrl =
      url.pathname === '/turn-status'
        ? 'https://quota/status'
        : 'https://quota/credentials';

    const doRes = await stub.fetch(doUrl, {
      method: request.method,
      headers: { 'X-EchoLink-Uid': uid },
    });
    const body = await doRes.text();
    return new Response(body, {
      status: doRes.status,
      headers: {
        'Content-Type': 'application/json',
        ...corsHeaders(),
      },
    });
  },

  async scheduled(_event: ScheduledEvent, env: Env): Promise<void> {
    const id = env.TURN_QUOTA.idFromName('global-turn-quota');
    const stub = env.TURN_QUOTA.get(id);
    await stub.fetch('https://quota/sync', { method: 'POST' });

    // Run 30-day D1 retention cleanup in controlled daily batches (02:00-02:04 UTC)
    // instead of every 5 minutes alongside TURN analytics.
    const nowUtc = new Date();
    const isDailyCleanupWindow =
      nowUtc.getUTCHours() === 2 && nowUtc.getUTCMinutes() < 5;
    if (env.LOCATION_DB && isDailyCleanupWindow) {
      const quotaConfig = getD1QuotaConfig(env);
      const snap = await getAccountD1QuotaSnapshot({
        accountId: env.CLOUDFLARE_ACCOUNT_ID,
        analyticsToken: env.CLOUDFLARE_ANALYTICS_API_TOKEN,
        config: quotaConfig,
        forceRefresh: true,
      });
      if (snap.retentionCleanupAllowed) {
        // Run up to D1_RETENTION_MAX_BATCHES (default 40 x 500 = 20,000 rows/day),
        // stopping early if fewer expired rows remain or daily writes hit 95%.
        let estimatedWritten = snap.accountRowsWrittenToday;
        const maxWrites =
          (quotaConfig.dailyWriteLimit * quotaConfig.stopHistoryPct) / 100;
        for (let i = 0; i < quotaConfig.retentionMaxBatches; i++) {
          if (estimatedWritten >= maxWrites) break;
          const res = await cleanupExpiredLocations(
            env.LOCATION_DB,
            quotaConfig.retentionDays,
            quotaConfig.retentionBatchSize,
          );
          estimatedWritten += res.deletedRowsWritten;
          if (
            res.deletedRowsWritten === 0 ||
            res.rowsDeletedEstimate < quotaConfig.retentionBatchSize
          ) {
            break;
          }
        }
      }
    }
  },
};

/**
 * Strongly consistent, single-threaded Durable Object holding the central
 * monthly TURN quota state, analytics sync timestamp, and issued credentials.
 */
export function prunePingMaps(
  claimMap: Record<string, number>,
  lastMap: Record<string, number>,
  nowMs: number,
  ttlMs = 5 * 60 * 1000,
): void {
  for (const [k, ts] of Object.entries(claimMap)) {
    if (nowMs - ts > ttlMs) {
      delete claimMap[k];
    }
  }
  for (const [k, ts] of Object.entries(lastMap)) {
    if (nowMs - ts > ttlMs) {
      delete lastMap[k];
    }
  }
}

export class TurnQuotaCoordinator {
  constructor(
    private readonly state: DurableObjectState,
    private readonly env: Env,
  ) {}

  async fetch(request: Request): Promise<Response> {
    const url = new URL(request.url);
    const now = new Date();
    let stored = await this.loadAndRolloverMonth(now);

    if (url.pathname === '/ping-claim') {
      const { uid, pingId } = (await request.json()) as {
        uid: string;
        pingId: string;
      };
      const nowMs = Date.now();
      const claimMap =
        (await this.state.storage.get<Record<string, number>>('pingClaims')) ??
        {};
      const lastMap =
        (await this.state.storage.get<Record<string, number>>('pingLastMs')) ??
        {};

      prunePingMaps(claimMap, lastMap, nowMs);

      const lastUidMs = lastMap[uid] ?? 0;
      if (nowMs - lastUidMs < 5000) {
        return new Response(
          JSON.stringify({ ok: false, reason: 'rate_limited' }),
          { status: 429, headers: { 'Content-Type': 'application/json' } },
        );
      }

      if (claimMap[pingId] !== undefined) {
        return new Response(
          JSON.stringify({ ok: false, reason: 'duplicate_ping' }),
          { status: 409, headers: { 'Content-Type': 'application/json' } },
        );
      }

      claimMap[pingId] = nowMs;
      lastMap[uid] = nowMs;
      await this.state.storage.put('pingClaims', claimMap);
      await this.state.storage.put('pingLastMs', lastMap);
      return new Response(JSON.stringify({ ok: true }), {
        status: 200,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    if (url.pathname === '/sync') {
      stored = await this.syncAnalyticsIfNeeded(stored, now, true);
      const status = this.computeStatus(stored, now);
      return new Response(JSON.stringify(status), {
        status: 200,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    if (url.pathname === '/status') {
      stored = await this.syncAnalyticsIfNeeded(stored, now, false);
      const status = this.computeStatus(stored, now);
      return new Response(JSON.stringify(status), {
        status: 200,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    if (url.pathname === '/credentials') {
      stored = await this.syncAnalyticsIfNeeded(stored, now, false);
      const status = this.computeStatus(stored, now);

      if (!status.relayEnabled || status.usedGB >= status.monthlyLimitGB) {
        stored.relayEnabled = false;
        await this.revokeActiveCredentials(stored);
        await this.state.storage.put('quota', stored);
        return new Response(
          JSON.stringify({
            error: status.reason ?? 'Monthly TURN relay allowance reached.',
            code: 'TURN_QUOTA_EXHAUSTED',
            status,
          }),
          { status: 403, headers: { 'Content-Type': 'application/json' } },
        );
      }

      if (!status.turnAvailable) {
        return new Response(
          JSON.stringify({
            error:
              status.reason ??
              'TURN analytics unavailable or stale; failing closed.',
            code: 'TURN_ANALYTICS_UNAVAILABLE',
            status,
          }),
          { status: 503, headers: { 'Content-Type': 'application/json' } },
        );
      }

      if (!this.env.TURN_KEY_ID || !this.env.TURN_KEY_API_TOKEN) {
        return new Response(
          JSON.stringify({
            error: 'Worker is missing TURN_KEY_ID or TURN_KEY_API_TOKEN.',
          }),
          { status: 500, headers: { 'Content-Type': 'application/json' } },
        );
      }

      const parsedTtl = Number.parseInt(
        this.env.TURN_CREDENTIAL_TTL_SECONDS ?? '3600',
        10,
      );
      const ttl =
        Number.isFinite(parsedTtl) && parsedTtl >= 60 && parsedTtl <= 3600
          ? parsedTtl
          : 3600;

      const cfEndpoint = `https://rtc.live.cloudflare.com/v1/turn/keys/${encodeURIComponent(
        this.env.TURN_KEY_ID,
      )}/credentials/generate-ice-servers`;

      const cfRes = await fetch(cfEndpoint, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${this.env.TURN_KEY_API_TOKEN}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ ttl }),
      });

      if (!cfRes.ok) {
        return new Response(
          JSON.stringify({
            error: 'Failed to generate TURN credentials from Cloudflare.',
            upstreamStatus: cfRes.status,
          }),
          { status: 502, headers: { 'Content-Type': 'application/json' } },
        );
      }

      const data = (await cfRes.json()) as {
        iceServers?: unknown;
      };
      const normalizedServers = Array.isArray(data.iceServers)
        ? data.iceServers
        : data.iceServers && typeof data.iceServers === 'object'
          ? [data.iceServers]
          : [];

      const expiresAtMs = now.getTime() + ttl * 1000;
      const usernames = new Set<string>();
      for (const item of normalizedServers) {
        if (item && typeof item === 'object' && 'username' in item) {
          const u = (item as { username?: unknown }).username;
          if (typeof u === 'string' && u.length > 0) {
            usernames.add(u);
          }
        }
      }
      for (const username of usernames) {
        stored.issuedCredentials.push({ username, expiresAtMs });
      }
      // Prune already-expired credential records.
      stored.issuedCredentials = stored.issuedCredentials.filter(
        (c) => c.expiresAtMs > now.getTime(),
      );
      await this.state.storage.put('quota', stored);

      console.log(
        JSON.stringify({
          event: 'turn_credentials_issued',
          serversCount: normalizedServers.length,
          hasCredentials: usernames.size > 0,
          ttl,
        }),
      );

      return new Response(
        JSON.stringify({
          iceServers: normalizedServers,
          ttl,
          expiresAt: new Date(expiresAtMs).toISOString(),
          status,
        }),
        { status: 200, headers: { 'Content-Type': 'application/json' } },
      );
    }

    return new Response(JSON.stringify({ error: 'Not found' }), { status: 404 });
  }

  private async loadAndRolloverMonth(now: Date): Promise<StoredQuotaState> {
    const currentMonth = getMonthKeyUtc(now);
    const existing = await this.state.storage.get<StoredQuotaState>('quota');
    if (!existing || existing.monthKey !== currentMonth) {
      const fresh: StoredQuotaState = {
        monthKey: currentMonth,
        relayEnabled: true,
        usage: {
          egressBytes: 0,
          ingressBytes: 0,
          byKey: {},
          lastUpdatedAt: null,
        },
        issuedCredentials: [],
      };
      await this.state.storage.put('quota', fresh);
      return fresh;
    }
    return existing;
  }

  private async syncAnalyticsIfNeeded(
    stored: StoredQuotaState,
    now: Date,
    force: boolean,
  ): Promise<StoredQuotaState> {
    const syncIntervalMs =
      (Number.parseFloat(this.env.ANALYTICS_SYNC_INTERVAL_MINUTES ?? '5') || 5) *
      60 *
      1000;
    const lastMs = stored.usage.lastUpdatedAt
      ? Date.parse(stored.usage.lastUpdatedAt)
      : 0;
    if (!force && lastMs > 0 && now.getTime() - lastMs < syncIntervalMs) {
      return stored;
    }

    if (
      !this.env.CLOUDFLARE_ACCOUNT_ID ||
      !this.env.CLOUDFLARE_ANALYTICS_API_TOKEN
    ) {
      return stored;
    }

    try {
      const freshUsage = await fetchCloudflareTurnAnalytics({
        accountId: this.env.CLOUDFLARE_ACCOUNT_ID,
        apiToken: this.env.CLOUDFLARE_ANALYTICS_API_TOKEN,
        monthStartIso: getMonthStartUtcIso(now),
        nowIso: now.toISOString(),
      });
      stored.usage = freshUsage;

      const thresholds = getThresholds(this.env);
      const status = evaluateQuotaStatus({
        usage: freshUsage,
        thresholds,
        relayEnabled: stored.relayEnabled,
        analyticsStaleOrUnavailable: false,
        now,
      });

      if (status.usedGB >= thresholds.monthlyLimitGB) {
        stored.relayEnabled = false;
        await this.revokeActiveCredentials(stored);
      }

      await this.state.storage.put('quota', stored);
    } catch {
      // Leave stored.usage.lastUpdatedAt unchanged so fail-closed staleness triggers.
    }

    return stored;
  }

  private computeStatus(stored: StoredQuotaState, now: Date): TurnQuotaStatus {
    const staleMaxMs =
      (Number.parseFloat(this.env.ANALYTICS_STALE_MAX_MINUTES ?? '15') || 15) *
      60 *
      1000;
    const lastMs = stored.usage.lastUpdatedAt
      ? Date.parse(stored.usage.lastUpdatedAt)
      : 0;
    const analyticsStaleOrUnavailable =
      !stored.usage.lastUpdatedAt ||
      !Number.isFinite(lastMs) ||
      now.getTime() - lastMs > staleMaxMs;

    return evaluateQuotaStatus({
      usage: stored.usage,
      thresholds: getThresholds(this.env),
      relayEnabled: stored.relayEnabled,
      analyticsStaleOrUnavailable,
      now,
    });
  }

  private async revokeActiveCredentials(stored: StoredQuotaState): Promise<void> {
    if (!this.env.TURN_KEY_ID || !this.env.TURN_KEY_API_TOKEN) return;
    const nowMs = Date.now();
    const active = stored.issuedCredentials.filter((c) => c.expiresAtMs > nowMs);
    for (const cred of active) {
      try {
        await fetch(
          `https://rtc.live.cloudflare.com/v1/turn/keys/${encodeURIComponent(
            this.env.TURN_KEY_ID,
          )}/credentials/${encodeURIComponent(cred.username)}/revoke`,
          {
            method: 'POST',
            headers: {
              Authorization: `Bearer ${this.env.TURN_KEY_API_TOKEN}`,
              'Content-Type': 'application/json',
            },
          },
        );
      } catch {
        // Best-effort revocation; continue revoking remaining active credentials.
      }
    }
    stored.issuedCredentials = [];
  }
}

async function fetchCloudflareTurnAnalytics(params: {
  accountId: string;
  apiToken: string;
  monthStartIso: string;
  nowIso: string;
}): Promise<TurnUsageSnapshot> {
  const query = `
    query EchoLinkTurnMonthlyUsage($accountTag: string!, $start: Time!, $end: Time!) {
      viewer {
        accounts(filter: { accountTag: $accountTag }) {
          callsTurnUsageAdaptiveGroups(
            filter: { datetime_geq: $start, datetime_leq: $end }
            limit: 1000
          ) {
            sum {
              egressBytes
              ingressBytes
            }
            dimensions {
              keyId
            }
          }
        }
      }
    }
  `;

  const res = await fetch('https://api.cloudflare.com/client/v4/graphql', {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${params.apiToken}`,
      'Content-Type': 'application/json',
    },
    body: JSON.stringify({
      query,
      variables: {
        accountTag: params.accountId,
        start: params.monthStartIso,
        end: params.nowIso,
      },
    }),
  });

  if (!res.ok) {
    throw new Error(`Cloudflare GraphQL HTTP ${res.status}`);
  }

  const json = (await res.json()) as {
    errors?: Array<{ message: string }>;
    data?: {
      viewer?: {
        accounts?: Array<{
          callsTurnUsageAdaptiveGroups?: Array<{
            sum?: { egressBytes?: number; ingressBytes?: number };
            dimensions?: { keyId?: string };
          }>;
        }>;
      };
    };
  };

  if (json.errors && json.errors.length > 0) {
    throw new Error(json.errors[0].message);
  }

  const groups =
    json.data?.viewer?.accounts?.[0]?.callsTurnUsageAdaptiveGroups ?? [];
  let egressBytes = 0;
  let ingressBytes = 0;
  const byKey: Record<string, { egressBytes: number; ingressBytes: number }> = {};

  for (const g of groups) {
    const e = g.sum?.egressBytes ?? 0;
    const i = g.sum?.ingressBytes ?? 0;
    const keyId = g.dimensions?.keyId ?? 'unknown';
    egressBytes += e;
    ingressBytes += i;
    byKey[keyId] = {
      egressBytes: (byKey[keyId]?.egressBytes ?? 0) + e,
      ingressBytes: (byKey[keyId]?.ingressBytes ?? 0) + i,
    };
  }

  return {
    egressBytes,
    ingressBytes,
    byKey,
    lastUpdatedAt: params.nowIso,
  };
}

function isRateLimited(uid: string): boolean {
  const now = Date.now();
  const windowStart = now - RATE_LIMIT_WINDOW_MS;
  const recent = (userRequestTimestamps.get(uid) ?? []).filter(
    (ts) => ts > windowStart,
  );
  if (recent.length >= RATE_LIMIT_MAX_REQUESTS) {
    userRequestTimestamps.set(uid, recent);
    return true;
  }
  recent.push(now);
  userRequestTimestamps.set(uid, recent);
  return false;
}

function corsHeaders(): Record<string, string> {
  return {
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Allow-Methods': 'GET, POST, DELETE, OPTIONS',
    'Access-Control-Allow-Headers': 'Authorization, Content-Type',
  };
}

function jsonResponse(
  body: unknown,
  status = 200,
  extraHeaders: Record<string, string> = {},
): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      'Content-Type': 'application/json',
      ...corsHeaders(),
      ...extraHeaders,
    },
  });
}
