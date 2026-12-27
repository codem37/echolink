/**
 * Authenticated GPS location routes backed by Cloudflare D1 (`LOCATION_DB`).
 *
 * Routes:
 *   POST   /location/current   (Transmitter only - ~5s live update when online)
 *   POST   /location/batch     (Transmitter only - offline/periodic history batch)
 *   GET    /location/current   (Listener or Transmitter in active pair)
 *   GET    /location/history   (Listener or Transmitter in active pair)
 *   DELETE /location/history   (Listener only - clears history + current)
 *   GET    /location/quota     (Authenticated pair member - D1 usage & limits)
 */

import {
  FirestoreAuthError,
  invalidatePairAuthCache,
  verifyFirestorePairMembership,
} from './auth';
import {
  deletePairLocationData,
  getAccountD1QuotaSnapshot,
  getCurrentAndRecentHistory,
  getPairDeletedGeneration,
  insertLocationHistoryBatch,
  isValidCoordinate,
  type D1QuotaConfig,
  type LocationPointInput,
} from './d1_repository';

export interface LocationEnv {
  LOCATION_DB: D1Database;
  FIREBASE_PROJECT_ID: string;
  CLOUDFLARE_ACCOUNT_ID?: string;
  CLOUDFLARE_ANALYTICS_API_TOKEN?: string;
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
}

export function getD1QuotaConfig(env: LocationEnv): D1QuotaConfig {
  return {
    dailyWriteLimit: Number.parseInt(env.D1_DAILY_WRITE_LIMIT ?? '100000', 10) || 100000,
    dailyReadLimit: Number.parseInt(env.D1_DAILY_READ_LIMIT ?? '5000000', 10) || 5000000,
    storageLimitBytes:
      Number.parseInt(env.D1_STORAGE_LIMIT_BYTES ?? '500000000', 10) || 500000000,
    warningPct: Number.parseFloat(env.D1_WARNING_PCT ?? '70') || 70,
    criticalPct: Number.parseFloat(env.D1_CRITICAL_PCT ?? '85') || 85,
    stopHistoryPct: Number.parseFloat(env.D1_STOP_HISTORY_PCT ?? '95') || 95,
    retentionDays: Number.parseInt(env.LOCATION_RETENTION_DAYS ?? '30', 10) || 30,
    retentionBatchSize:
      Number.parseInt(env.D1_RETENTION_BATCH_SIZE ?? '500', 10) || 500,
    retentionMaxBatches:
      Number.parseInt(env.D1_RETENTION_MAX_BATCHES ?? '40', 10) || 40,
  };
}

export async function handleLocationRoute(params: {
  request: Request;
  env: LocationEnv;
  uid: string;
  idToken: string;
  corsHeaders: Record<string, string>;
}): Promise<Response> {
  const { request, env, uid, idToken, corsHeaders } = params;
  const url = new URL(request.url);
  const path = url.pathname;
  const json = (body: unknown, status = 200) =>
    new Response(JSON.stringify(body), {
      status,
      headers: { 'Content-Type': 'application/json', ...corsHeaders },
    });

  if (!env.LOCATION_DB) {
    return json({ error: 'D1 LOCATION_DB binding is not configured.' }, 500);
  }

  const quotaConfig = getD1QuotaConfig(env);

  if (path === '/location/quota' && request.method === 'GET') {
    const snap = await getAccountD1QuotaSnapshot({
      accountId: env.CLOUDFLARE_ACCOUNT_ID,
      analyticsToken: env.CLOUDFLARE_ANALYTICS_API_TOKEN,
      config: quotaConfig,
    });
    return json(snap);
  }

  // Extract pairId from query param (GET/DELETE) or JSON body (POST)
  let bodyData: Record<string, unknown> = {};
  if (request.method === 'POST') {
    try {
      bodyData = (await request.json()) as Record<string, unknown>;
    } catch {
      return json({ error: 'Invalid JSON request body.' }, 400);
    }
  }

  const pairId =
    (typeof bodyData.pairId === 'string' ? bodyData.pairId : null) ??
    url.searchParams.get('pairId') ??
    '';

  if (!pairId) {
    return json({ error: 'pairId is required.' }, 400);
  }

  const authCacheSeconds =
    Number.parseInt(env.PAIR_AUTH_CACHE_SECONDS ?? '30', 10) || 30;
  let pair;
  try {
    pair = await verifyFirestorePairMembership({
      projectId: env.FIREBASE_PROJECT_ID,
      pairId,
      uid,
      idToken,
      cacheTtlSeconds: authCacheSeconds,
    });
  } catch (err) {
    const msg = err instanceof Error ? err.message : 'Authorization failed';
    const status = err instanceof FirestoreAuthError ? err.status : 503;
    return json({ error: msg }, status);
  }

  // POST /location/current -> Inserts single live fix into location_history (no duplicate location_current write)
  if (path === '/location/current' && request.method === 'POST') {
    if (pair.transmitterUid !== uid) {
      return json({ error: 'Forbidden: only Person A (Transmitter) can update location.' }, 403);
    }

    const point: LocationPointInput = {
      id: typeof bodyData.id === 'string' ? bodyData.id : `${pairId}-${Date.now()}`,
      pairId,
      transmitterUserId: uid,
      latitude: Number(bodyData.latitude),
      longitude: Number(bodyData.longitude),
      accuracy: Number(bodyData.accuracy ?? 0),
      recordedAt:
        typeof bodyData.recordedAt === 'string'
          ? bodyData.recordedAt
          : new Date().toISOString(),
    };

    if (!isValidCoordinate(point)) {
      return json({ error: 'Invalid GPS coordinate payload.' }, 400);
    }

    const deletedGeneration = await getPairDeletedGeneration(
      env.LOCATION_DB,
      pairId,
    );
    const sessionGeneration =
      typeof bodyData.sessionGeneration === 'number' &&
      Number.isFinite(bodyData.sessionGeneration)
        ? bodyData.sessionGeneration
        : null;
    if (
      deletedGeneration > 0 &&
      (sessionGeneration === null || sessionGeneration < deletedGeneration)
    ) {
      return json(
        {
          error: 'Location history was deleted by listener.',
          code: 'HISTORY_DELETED',
          deletedGeneration,
        },
        410,
      );
    }

    const quota = await getAccountD1QuotaSnapshot({
      accountId: env.CLOUDFLARE_ACCOUNT_ID,
      analyticsToken: env.CLOUDFLARE_ANALYTICS_API_TOKEN,
      config: quotaConfig,
    });

    if (!quota.historyUploadsAllowed || quota.remainingDailyWrites <= 0) {
      return json(
        {
          error:
            'Daily D1 write allowance near limit. Location preserved locally on device.',
          code: 'D1_QUOTA_EXHAUSTED',
          quota,
        },
        429,
      );
    }

    const result = await insertLocationHistoryBatch(env.LOCATION_DB, [point]);
    return json({ ok: true, ...result, quota });
  }

  // POST /location/batch -> Transmitter only
  if (path === '/location/batch' && request.method === 'POST') {
    if (pair.transmitterUid !== uid) {
      return json({ error: 'Forbidden: only Person A (Transmitter) can upload history.' }, 403);
    }

    const rawRecords = Array.isArray(bodyData.records) ? bodyData.records : [];
    if (rawRecords.length === 0 || rawRecords.length > 100) {
      return json(
        { error: 'records must contain between 1 and 100 coordinates.' },
        400,
      );
    }

    const validPoints: LocationPointInput[] = [];
    for (const r of rawRecords) {
      if (!r || typeof r !== 'object') continue;
      const item = r as Record<string, unknown>;
      const point: LocationPointInput = {
        id: String(item.id ?? ''),
        pairId,
        transmitterUserId: uid,
        latitude: Number(item.latitude),
        longitude: Number(item.longitude),
        accuracy: Number(item.accuracy ?? 0),
        recordedAt: String(item.recordedAt ?? ''),
      };
      if (isValidCoordinate(point)) {
        validPoints.push(point);
      }
    }

    if (validPoints.length === 0) {
      return json({ error: 'No valid GPS coordinates in batch.' }, 400);
    }

    const deletedGeneration = await getPairDeletedGeneration(
      env.LOCATION_DB,
      pairId,
    );
    const sessionGeneration =
      typeof bodyData.sessionGeneration === 'number' &&
      Number.isFinite(bodyData.sessionGeneration)
        ? bodyData.sessionGeneration
        : null;
    if (
      deletedGeneration > 0 &&
      (sessionGeneration === null || sessionGeneration < deletedGeneration)
    ) {
      return json(
        {
          error: 'Location history was deleted by listener.',
          code: 'HISTORY_DELETED',
          deletedGeneration,
        },
        410,
      );
    }

    const quota = await getAccountD1QuotaSnapshot({
      accountId: env.CLOUDFLARE_ACCOUNT_ID,
      analyticsToken: env.CLOUDFLARE_ANALYTICS_API_TOKEN,
      config: quotaConfig,
    });

    if (!quota.historyUploadsAllowed) {
      return json(
        {
          error:
            'D1 daily write allowance near limit (>=95%). Historical batch paused; pending coordinates remain safely stored on phone.',
          code: 'D1_HISTORY_PAUSED',
          quota,
        },
        429,
      );
    }

    const result = await insertLocationHistoryBatch(env.LOCATION_DB, validPoints);
    return json({ ok: true, ...result, quota });
  }

  // GET /location/control -> Returns server-issued deletion generation for upload fencing
  if (path === '/location/control' && request.method === 'GET') {
    const deletedGeneration = await getPairDeletedGeneration(
      env.LOCATION_DB,
      pairId,
    );
    return json({ pairId, deletedGeneration });
  }

  // GET /location/current or GET /location/history -> Authorized pair members
  if (
    (path === '/location/current' || path === '/location/history') &&
    request.method === 'GET'
  ) {
    const since = url.searchParams.get('since') ?? undefined;
    const limit = Number.parseInt(url.searchParams.get('limit') ?? '200', 10) || 200;
    const data = await getCurrentAndRecentHistory(
      env.LOCATION_DB,
      pairId,
      since,
      limit,
    );
    return json({
      pairId,
      current: data.current,
      history: path === '/location/history' ? data.history : undefined,
      rowsRead: data.rowsRead,
    });
  }

  // DELETE /location/history -> Listener-only; deletes both history and current location for pair
  if (path === '/location/history' && request.method === 'DELETE') {
    if (pair.listenerUid !== uid) {
      return json(
        { error: 'Forbidden: only Person B (Listener) can delete location history.' },
        403,
      );
    }
    invalidatePairAuthCache(pairId);
    const res = await deletePairLocationData(env.LOCATION_DB, pairId);
    return json({ ok: true, pairId, ...res });
  }

  return json({ error: 'Not found' }, 404);
}
