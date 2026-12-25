import test from 'node:test';
import assert from 'node:assert/strict';

function evaluateD1Quota({ rowsWrittenToday, databaseSizeBytes }) {
  const dailyWriteLimit = 100000;
  const storageLimitBytes = 500000000;
  const warningPct = 70;
  const criticalPct = 85;
  const stopHistoryPct = 95;

  const writeUsagePct = Math.round((rowsWrittenToday / dailyWriteLimit) * 10000) / 100;
  const storageUsagePct = Math.round((databaseSizeBytes / storageLimitBytes) * 10000) / 100;
  const maxPct = Math.max(writeUsagePct, storageUsagePct);

  let warningLevel = 'GREEN';
  if (maxPct >= stopHistoryPct) {
    warningLevel = 'STOP_HISTORY';
  } else if (maxPct >= criticalPct) {
    warningLevel = 'RED';
  } else if (maxPct >= warningPct) {
    warningLevel = 'ORANGE';
  }

  return {
    writeUsagePct,
    storageUsagePct,
    warningLevel,
    historyUploadsAllowed: maxPct < stopHistoryPct,
    retentionCleanupAllowed: maxPct < stopHistoryPct,
  };
}

test('D1 quota stays GREEN below 70% daily writes (24h 5s tracking = 69,120 writes/day)', () => {
  const res = evaluateD1Quota({ rowsWrittenToday: 69120, databaseSizeBytes: 5_000_000 });
  assert.equal(res.warningLevel, 'GREEN');
  assert.equal(res.historyUploadsAllowed, true);
  assert.equal(res.retentionCleanupAllowed, true);
});

test('D1 quota warns ORANGE at 70%, RED at 85%, and stops history+cleanup at 95%', () => {
  const orange = evaluateD1Quota({ rowsWrittenToday: 70000, databaseSizeBytes: 1_000_000 });
  assert.equal(orange.warningLevel, 'ORANGE');
  assert.equal(orange.retentionCleanupAllowed, true);

  const red = evaluateD1Quota({ rowsWrittenToday: 85000, databaseSizeBytes: 1_000_000 });
  assert.equal(red.warningLevel, 'RED');
  assert.equal(red.retentionCleanupAllowed, true);
  assert.equal(red.historyUploadsAllowed, true);

  const stop = evaluateD1Quota({ rowsWrittenToday: 95000, databaseSizeBytes: 1_000_000 });
  assert.equal(stop.warningLevel, 'STOP_HISTORY');
  assert.equal(stop.historyUploadsAllowed, false);
  assert.equal(stop.retentionCleanupAllowed, false);
});
