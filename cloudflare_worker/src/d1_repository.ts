/**
 * Cloudflare D1 repository for GPS current-location, 30-day history,
 * quota-aware retention cleanup, and account-wide D1 usage monitoring.
 */

export interface LocationPointInput {
  id: string;
  pairId: string;
  transmitterUserId: string;
  latitude: number;
  longitude: number;
  accuracy: number;
  recordedAt: string;
}

export interface D1QuotaConfig {
  dailyWriteLimit: number;
  dailyReadLimit: number;
  storageLimitBytes: number;
  warningPct: number;
  criticalPct: number;
  stopHistoryPct: number;
  retentionDays: number;
  retentionBatchSize: number;
  retentionMaxBatches: number;
}

export interface D1QuotaSnapshot {
  dayUtc: string;
  dailyWriteLimit: number;
  dailyReadLimit: number;
  storageLimitBytes: number;
  accountRowsWrittenToday: number;
  accountRowsReadToday: number;
  databaseSizeBytes: number;
  writeUsagePct: number;
  storageUsagePct: number;
  remainingDailyWrites: number;
  remainingStorageBytes: number;
  warningLevel: 'GREEN' | 'ORANGE' | 'RED' | 'STOP_HISTORY';
  historyUploadsAllowed: boolean;
  retentionCleanupAllowed: boolean;
  source: 'cloudflare_analytics' | 'd1_meta_fallback';
  lastSyncedAt: string;
}

export function isValidCoordinate(p: LocationPointInput): boolean {
  if (!p.id || p.id.length > 128) return false;
  if (!p.pairId || p.pairId.length > 128) return false;
  if (!Number.isFinite(p.latitude) || p.latitude < -90 || p.latitude > 90) {
    return false;
  }
  if (!Number.isFinite(p.longitude) || p.longitude < -180 || p.longitude > 180) {
    return false;
  }
  if (!Number.isFinite(p.accuracy) || p.accuracy < 0 || p.accuracy > 50000) {
    return false;
  }
  const ts = Date.parse(p.recordedAt);
  if (!Number.isFinite(ts)) return false;
  return true;
}

// Per-isolate fallback counters when Cloudflare Analytics token is unavailable.
let isolateDayUtc = new Date().toISOString().slice(0, 10);
let isolateRowsWritten = 0;
let isolateRowsRead = 0;
let lastKnownDbSizeBytes = 0;
let cachedAnalyticsSnapshot: D1QuotaSnapshot | null = null;
let cachedAnalyticsAtMs = 0;

function recordMetaUsage(meta?: {
  rows_written?: number;
  rows_read?: number;
  size_after?: number;
}) {
  const today = new Date().toISOString().slice(0, 10);
  if (today !== isolateDayUtc) {
    isolateDayUtc = today;
    isolateRowsWritten = 0;
    isolateRowsRead = 0;
  }
  if (meta?.rows_written) isolateRowsWritten += meta.rows_written;
  if (meta?.rows_read) isolateRowsRead += meta.rows_read;
  if (meta?.size_after && meta.size_after > 0) {
    lastKnownDbSizeBytes = meta.size_after;
  }
}

export function evaluateD1Quota(params: {
  rowsWrittenToday: number;
  rowsReadToday: number;
  databaseSizeBytes: number;
  config: D1QuotaConfig;
  source: 'cloudflare_analytics' | 'd1_meta_fallback';
  now?: Date;
}): D1QuotaSnapshot {
  const now = params.now ?? new Date();
  const { config } = params;
  const writeUsagePct =
    config.dailyWriteLimit > 0
      ? Math.round((params.rowsWrittenToday / config.dailyWriteLimit) * 10000) / 100
      : 100;
  const storageUsagePct =
    config.storageLimitBytes > 0
      ? Math.round((params.databaseSizeBytes / config.storageLimitBytes) * 10000) /
        100
      : 100;
  const maxPct = Math.max(writeUsagePct, storageUsagePct);

  let warningLevel: D1QuotaSnapshot['warningLevel'] = 'GREEN';
  if (maxPct >= config.stopHistoryPct) {
    warningLevel = 'STOP_HISTORY';
  } else if (maxPct >= config.criticalPct) {
    warningLevel = 'RED';
  } else if (maxPct >= config.warningPct) {
    warningLevel = 'ORANGE';
  }

  return {
    dayUtc: now.toISOString().slice(0, 10),
    dailyWriteLimit: config.dailyWriteLimit,
    dailyReadLimit: config.dailyReadLimit,
    storageLimitBytes: config.storageLimitBytes,
    accountRowsWrittenToday: params.rowsWrittenToday,
    accountRowsReadToday: params.rowsReadToday,
    databaseSizeBytes: params.databaseSizeBytes,
    writeUsagePct,
    storageUsagePct,
    remainingDailyWrites: Math.max(
      0,
      config.dailyWriteLimit - params.rowsWrittenToday,
    ),
    remainingStorageBytes: Math.max(
      0,
      config.storageLimitBytes - params.databaseSizeBytes,
    ),
    warningLevel,
    historyUploadsAllowed: maxPct < config.stopHistoryPct,
    retentionCleanupAllowed: maxPct < config.stopHistoryPct,
    source: params.source,
    lastSyncedAt: now.toISOString(),
  };
}

export async function getAccountD1QuotaSnapshot(params: {
  accountId?: string;
  analyticsToken?: string;
  config: D1QuotaConfig;
  forceRefresh?: boolean;
}): Promise<D1QuotaSnapshot> {
  const now = new Date();
  if (
    !params.forceRefresh &&
    cachedAnalyticsSnapshot &&
    Date.now() - cachedAnalyticsAtMs < 60_000
  ) {
    return cachedAnalyticsSnapshot;
  }

  if (params.accountId && params.analyticsToken) {
    try {
      const dayStart = `${now.toISOString().slice(0, 10)}T00:00:00Z`;
      const query = `
        query EchoLinkD1Usage($accountTag: string!, $dateStart: Date!, $nowIso: Time!) {
          viewer {
            accounts(filter: { accountTag: $accountTag }) {
              d1AnalyticsAdaptiveGroups(
                filter: { date_geq: $dateStart, datetime_leq: $nowIso }
                limit: 100
              ) {
                sum {
                  rowsRead
                  rowsWritten
                }
              }
              d1StorageAdaptiveGroups(limit: 20) {
                max {
                  databaseSizeBytes
                }
              }
            }
          }
        }
      `;

      const res = await fetch('https://api.cloudflare.com/client/v4/graphql', {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${params.analyticsToken}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          query,
          variables: {
            accountTag: params.accountId,
            dateStart: dayStart.slice(0, 10),
            nowIso: now.toISOString(),
          },
        }),
      });

      if (res.ok) {
        const json = (await res.json()) as {
          errors?: unknown[];
          data?: {
            viewer?: {
              accounts?: Array<{
                d1AnalyticsAdaptiveGroups?: Array<{
                  sum?: { rowsRead?: number; rowsWritten?: number };
                }>;
                d1StorageAdaptiveGroups?: Array<{
                  max?: { databaseSizeBytes?: number };
                }>;
              }>;
            };
          };
        };

        if (!json.errors?.length) {
          const acc = json.data?.viewer?.accounts?.[0];
          const analytics = acc?.d1AnalyticsAdaptiveGroups ?? [];
          let rowsWritten = 0;
          let rowsRead = 0;
          for (const g of analytics) {
            rowsWritten += g.sum?.rowsWritten ?? 0;
            rowsRead += g.sum?.rowsRead ?? 0;
          }
          let dbSize = lastKnownDbSizeBytes;
          for (const s of acc?.d1StorageAdaptiveGroups ?? []) {
            dbSize = Math.max(dbSize, s.max?.databaseSizeBytes ?? 0);
          }
          const snap = evaluateD1Quota({
            rowsWrittenToday: Math.max(rowsWritten, isolateRowsWritten),
            rowsReadToday: Math.max(rowsRead, isolateRowsRead),
            databaseSizeBytes: dbSize,
            config: params.config,
            source: 'cloudflare_analytics',
            now,
          });
          cachedAnalyticsSnapshot = snap;
          cachedAnalyticsAtMs = Date.now();
          return snap;
        }
      }
    } catch {
      // Fall back to D1 query metadata counters below.
    }
  }

  return evaluateD1Quota({
    rowsWrittenToday: isolateRowsWritten,
    rowsReadToday: isolateRowsRead,
    databaseSizeBytes: lastKnownDbSizeBytes,
    config: params.config,
    source: 'd1_meta_fallback',
    now,
  });
}

export async function upsertCurrentLocation(
  db: D1Database,
  point: LocationPointInput,
  sharingEnabled = true,
): Promise<{ rowsWritten: number; sizeAfter: number }> {
  const receivedAt = new Date().toISOString();
  const stmt = db
    .prepare(
      `INSERT INTO location_current (
         pair_id, transmitter_user_id, latitude, longitude, accuracy, recorded_at, received_at, sharing_enabled
       ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
       ON CONFLICT(pair_id) DO UPDATE SET
         transmitter_user_id = excluded.transmitter_user_id,
         latitude = excluded.latitude,
         longitude = excluded.longitude,
         accuracy = excluded.accuracy,
         recorded_at = excluded.recorded_at,
         received_at = excluded.received_at,
         sharing_enabled = excluded.sharing_enabled
       WHERE excluded.recorded_at >= location_current.recorded_at`,
    )
    .bind(
      point.pairId,
      point.transmitterUserId,
      point.latitude,
      point.longitude,
      point.accuracy,
      point.recordedAt,
      receivedAt,
      sharingEnabled ? 1 : 0,
    );

  const res = await stmt.run();
  recordMetaUsage(res.meta);
  return {
    rowsWritten: res.meta.rows_written ?? 1,
    sizeAfter: res.meta.size_after ?? 0,
  };
}

export async function insertLocationHistoryBatch(
  db: D1Database,
  points: LocationPointInput[],
): Promise<{
  acceptedCount: number;
  rowsWritten: number;
  sizeAfter: number;
}> {
  if (points.length === 0) {
    return { acceptedCount: 0, rowsWritten: 0, sizeAfter: lastKnownDbSizeBytes };
  }

  const receivedAt = new Date().toISOString();
  // Store each accepted GPS coordinate in location_history exactly once.
  // No duplicate location_current write is performed; GET /location/current
  // reads the latest row directly from idx_location_history_pair_time.
  const statements = points.map((p) =>
    db
      .prepare(
        `INSERT OR IGNORE INTO location_history (
           id, pair_id, transmitter_user_id, latitude, longitude, accuracy, recorded_at, received_at
         ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
      )
      .bind(
        p.id,
        p.pairId,
        p.transmitterUserId,
        p.latitude,
        p.longitude,
        p.accuracy,
        p.recordedAt,
        receivedAt,
      ),
  );

  const results = await db.batch(statements);
  let totalWritten = 0;
  let sizeAfter = lastKnownDbSizeBytes;
  for (const r of results) {
    recordMetaUsage(r.meta);
    totalWritten += r.meta.rows_written ?? 0;
    if (r.meta.size_after && r.meta.size_after > 0) {
      sizeAfter = r.meta.size_after;
    }
  }

  return {
    acceptedCount: points.length,
    rowsWritten: totalWritten,
    sizeAfter,
  };
}

export async function getCurrentAndRecentHistory(
  db: D1Database,
  pairId: string,
  sinceIso?: string,
  limit = 200,
) {
  const safeLimit = Math.min(Math.max(1, limit), 500);
  // Single indexed read from location_history (1 row read, 0 location_current writes).
  const currentRes = await db
    .prepare(
      `SELECT id, pair_id, transmitter_user_id, latitude, longitude, accuracy, recorded_at, received_at
       FROM location_history
       WHERE pair_id = ?
       ORDER BY recorded_at DESC
       LIMIT 1`,
    )
    .bind(pairId)
    .first();

  const historyQuery = sinceIso
    ? db
        .prepare(
          `SELECT id, pair_id, transmitter_user_id, latitude, longitude, accuracy, recorded_at, received_at
           FROM location_history
           WHERE pair_id = ? AND recorded_at > ?
           ORDER BY recorded_at DESC
           LIMIT ?`,
        )
        .bind(pairId, sinceIso, safeLimit)
    : db
        .prepare(
          `SELECT id, pair_id, transmitter_user_id, latitude, longitude, accuracy, recorded_at, received_at
           FROM location_history
           WHERE pair_id = ?
           ORDER BY recorded_at DESC
           LIMIT ?`,
        )
        .bind(pairId, safeLimit);

  const historyRes = await historyQuery.all();
  recordMetaUsage(historyRes.meta);

  return {
    current: currentRes ?? null,
    history: historyRes.results ?? [],
    rowsRead: (historyRes.meta.rows_read ?? 0) + 1,
  };
}

export async function ensureLocationControlTable(db: D1Database): Promise<void> {
  await db
    .prepare(
      `CREATE TABLE IF NOT EXISTS location_control (
        pair_id TEXT PRIMARY KEY,
        deleted_at TEXT NOT NULL
      )`,
    )
    .run();
}

export async function getPairDeletedAt(
  db: D1Database,
  pairId: string,
): Promise<string | null> {
  try {
    await ensureLocationControlTable(db);
    const row = await db
      .prepare(`SELECT deleted_at FROM location_control WHERE pair_id = ? LIMIT 1`)
      .bind(pairId)
      .first<{ deleted_at?: string }>();
    return typeof row?.deleted_at === 'string' ? row.deleted_at : null;
  } catch {
    return null;
  }
}

export async function deletePairLocationData(
  db: D1Database,
  pairId: string,
): Promise<{ rowsWritten: number; deletedAt: string }> {
  await ensureLocationControlTable(db);
  const deletedAt = new Date().toISOString();
  const results = await db.batch([
    db.prepare(`DELETE FROM location_history WHERE pair_id = ?`).bind(pairId),
    db.prepare(`DELETE FROM location_current WHERE pair_id = ?`).bind(pairId),
    db
      .prepare(
        `INSERT OR REPLACE INTO location_control (pair_id, deleted_at) VALUES (?, ?)`,
      )
      .bind(pairId, deletedAt),
  ]);
  let rowsWritten = 0;
  for (const r of results) {
    recordMetaUsage(r.meta);
    rowsWritten += r.meta.rows_written ?? 0;
  }
  return { rowsWritten, deletedAt };
}

export async function cleanupExpiredLocations(
  db: D1Database,
  retentionDays: number,
  batchSize: number,
): Promise<{ deletedRowsWritten: number; rowsDeletedEstimate: number }> {
  const cutoff = new Date(
    Date.now() - retentionDays * 24 * 60 * 60 * 1000,
  ).toISOString();
  const res = await db
    .prepare(
      `DELETE FROM location_history
       WHERE id IN (
         SELECT id FROM location_history
         WHERE recorded_at < ?
         ORDER BY recorded_at ASC
         LIMIT ?
       )`,
    )
    .bind(cutoff, batchSize)
    .run();
  recordMetaUsage(res.meta);
  const rowsWritten = res.meta.rows_written ?? 0;
  // Each deleted row removes 1 table row + 1 index entry = 2 rows_written.
  const rowsDeletedEstimate =
    res.meta.changes ?? Math.floor(rowsWritten / 2);
  return { deletedRowsWritten: rowsWritten, rowsDeletedEstimate };
}
