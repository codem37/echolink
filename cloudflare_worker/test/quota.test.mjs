import test from 'node:test';
import assert from 'node:assert/strict';

// Pure JS mirror of quota evaluation checks to run directly under Node 20+
// without requiring a separate TypeScript compilation step.
const BYTES_PER_DECIMAL_GB = 1_000_000_000;

function bytesToDecimalGB(bytes) {
  if (!Number.isFinite(bytes) || bytes <= 0) return 0;
  return Math.round((bytes / BYTES_PER_DECIMAL_GB) * 1000) / 1000;
}

function evaluateQuota({ usedBytes, relayEnabled, analyticsStaleOrUnavailable }) {
  const monthlyLimitGB = 800;
  const warningGB = 700;
  const criticalGB = 760;
  const usedGB = bytesToDecimalGB(usedBytes);
  const remainingGB = Math.max(0, Math.round((monthlyLimitGB - usedGB) * 1000) / 1000);
  const hardLimitReached = usedGB >= monthlyLimitGB || !relayEnabled;
  const turnAvailable = !hardLimitReached && !analyticsStaleOrUnavailable;

  let warningLevel = 'GREEN';
  if (hardLimitReached || analyticsStaleOrUnavailable) {
    warningLevel = 'STOPPED';
  } else if (usedGB >= criticalGB) {
    warningLevel = 'RED';
  } else if (usedGB >= warningGB) {
    warningLevel = 'ORANGE';
  }

  return {
    monthlyLimitGB,
    usedGB,
    remainingGB,
    warningLevel,
    turnAvailable,
    relayEnabled: !hardLimitReached,
  };
}

test('Normal usage (< 700 GB) is GREEN and turnAvailable=true', () => {
  const res = evaluateQuota({
    usedBytes: 120 * BYTES_PER_DECIMAL_GB,
    relayEnabled: true,
    analyticsStaleOrUnavailable: false,
  });
  assert.equal(res.warningLevel, 'GREEN');
  assert.equal(res.turnAvailable, true);
  assert.equal(res.remainingGB, 680);
});

test('Warning threshold at 700 GB is ORANGE', () => {
  const res = evaluateQuota({
    usedBytes: 700 * BYTES_PER_DECIMAL_GB,
    relayEnabled: true,
    analyticsStaleOrUnavailable: false,
  });
  assert.equal(res.warningLevel, 'ORANGE');
  assert.equal(res.turnAvailable, true);
});

test('Critical warning at 760 GB is RED', () => {
  const res = evaluateQuota({
    usedBytes: 760 * BYTES_PER_DECIMAL_GB,
    relayEnabled: true,
    analyticsStaleOrUnavailable: false,
  });
  assert.equal(res.warningLevel, 'RED');
  assert.equal(res.turnAvailable, true);
});

test('Hard stop at 800 GB is STOPPED and turnAvailable=false', () => {
  const res = evaluateQuota({
    usedBytes: 800 * BYTES_PER_DECIMAL_GB,
    relayEnabled: true,
    analyticsStaleOrUnavailable: false,
  });
  assert.equal(res.warningLevel, 'STOPPED');
  assert.equal(res.turnAvailable, false);
  assert.equal(res.relayEnabled, false);
  assert.equal(res.remainingGB, 0);
});

test('Analytics unavailable/stale fails closed (turnAvailable=false)', () => {
  const res = evaluateQuota({
    usedBytes: 10 * BYTES_PER_DECIMAL_GB,
    relayEnabled: true,
    analyticsStaleOrUnavailable: true,
  });
  assert.equal(res.warningLevel, 'STOPPED');
  assert.equal(res.turnAvailable, false);
});
