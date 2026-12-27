import test from 'node:test';
import assert from 'node:assert/strict';
import { evaluateD1Quota } from '../.test-dist/d1_repository.js';

const config = {
  dailyWriteLimit: 100000,
  storageLimitBytes: 500000000,
  warningPct: 70,
  criticalPct: 85,
  stopHistoryPct: 95,
  retentionDays: 30,
};

test('D1 quota stays GREEN below 70% daily writes (24h 5s tracking = 69,120 writes/day)', () => {
  const res = evaluateD1Quota({
    rowsWrittenToday: 69120,
    rowsReadToday: 0,
    databaseSizeBytes: 5_000_000,
    config,
    source: 'cloudflare_analytics',
  });
  assert.equal(res.warningLevel, 'GREEN');
  assert.equal(res.historyUploadsAllowed, true);
  assert.equal(res.retentionCleanupAllowed, true);
});

test('D1 quota warns ORANGE at 70%, RED at 85%, and stops history+cleanup at 95%', () => {
  const orange = evaluateD1Quota({
    rowsWrittenToday: 70000,
    rowsReadToday: 0,
    databaseSizeBytes: 1_000_000,
    config,
    source: 'cloudflare_analytics',
  });
  assert.equal(orange.warningLevel, 'ORANGE');
  assert.equal(orange.retentionCleanupAllowed, true);

  const red = evaluateD1Quota({
    rowsWrittenToday: 85000,
    rowsReadToday: 0,
    databaseSizeBytes: 1_000_000,
    config,
    source: 'cloudflare_analytics',
  });
  assert.equal(red.warningLevel, 'RED');
  assert.equal(red.retentionCleanupAllowed, true);
  assert.equal(red.historyUploadsAllowed, true);

  const stop = evaluateD1Quota({
    rowsWrittenToday: 95000,
    rowsReadToday: 0,
    databaseSizeBytes: 1_000_000,
    config,
    source: 'cloudflare_analytics',
  });
  assert.equal(stop.warningLevel, 'STOP_HISTORY');
  assert.equal(stop.historyUploadsAllowed, false);
  assert.equal(stop.retentionCleanupAllowed, false);
});
