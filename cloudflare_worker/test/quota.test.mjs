import test from 'node:test';
import assert from 'node:assert/strict';
import {
  BYTES_PER_DECIMAL_GB,
  evaluateQuotaStatus,
} from '../.test-dist/quota.js';

const thresholds = {
  monthlyLimitGB: 800,
  warningGB: 700,
  criticalGB: 760,
};

function makeUsage(egressBytes) {
  return {
    egressBytes,
    ingressBytes: 0,
    byKey: {},
    lastUpdatedAt: new Date().toISOString(),
  };
}

test('Normal usage (< 700 GB) is GREEN and turnAvailable=true', () => {
  const res = evaluateQuotaStatus({
    usage: makeUsage(120 * BYTES_PER_DECIMAL_GB),
    thresholds,
    relayEnabled: true,
    analyticsStaleOrUnavailable: false,
  });
  assert.equal(res.warningLevel, 'GREEN');
  assert.equal(res.turnAvailable, true);
  assert.equal(res.remainingGB, 680);
});

test('Warning threshold at 700 GB is ORANGE', () => {
  const res = evaluateQuotaStatus({
    usage: makeUsage(700 * BYTES_PER_DECIMAL_GB),
    thresholds,
    relayEnabled: true,
    analyticsStaleOrUnavailable: false,
  });
  assert.equal(res.warningLevel, 'ORANGE');
  assert.equal(res.turnAvailable, true);
});

test('Critical warning at 760 GB is RED', () => {
  const res = evaluateQuotaStatus({
    usage: makeUsage(760 * BYTES_PER_DECIMAL_GB),
    thresholds,
    relayEnabled: true,
    analyticsStaleOrUnavailable: false,
  });
  assert.equal(res.warningLevel, 'RED');
  assert.equal(res.turnAvailable, true);
});

test('Hard stop at 800 GB is STOPPED and turnAvailable=false', () => {
  const res = evaluateQuotaStatus({
    usage: makeUsage(800 * BYTES_PER_DECIMAL_GB),
    thresholds,
    relayEnabled: true,
    analyticsStaleOrUnavailable: false,
  });
  assert.equal(res.warningLevel, 'STOPPED');
  assert.equal(res.turnAvailable, false);
  assert.equal(res.relayEnabled, false);
});

test('Analytics unavailable/stale fails closed (turnAvailable=false)', () => {
  const res = evaluateQuotaStatus({
    usage: makeUsage(50 * BYTES_PER_DECIMAL_GB),
    thresholds,
    relayEnabled: true,
    analyticsStaleOrUnavailable: true,
  });
  assert.equal(res.warningLevel, 'STOPPED');
  assert.equal(res.turnAvailable, false);
});
