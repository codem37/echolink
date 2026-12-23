/**
 * Pure quota calculation & UTC monthly boundary helpers.
 * Uses decimal billing units (1 GB = 1,000,000,000 bytes).
 */

export type WarningLevel = 'GREEN' | 'ORANGE' | 'RED' | 'STOPPED';

export interface QuotaThresholds {
  monthlyLimitGB: number;
  warningGB: number;
  criticalGB: number;
}

export interface TurnUsageSnapshot {
  egressBytes: number;
  ingressBytes: number;
  byKey: Record<string, { egressBytes: number; ingressBytes: number }>;
  lastUpdatedAt: string | null;
}

export interface TurnQuotaStatus {
  monthlyLimitGB: number;
  usedGB: number;
  remainingGB: number;
  egressGB: number;
  ingressGB: number;
  warningLevel: WarningLevel;
  turnAvailable: boolean;
  relayEnabled: boolean;
  reason: string | null;
  resetAt: string;
  lastUpdatedAt: string | null;
  byKey: Record<string, { egressGB: number; ingressGB: number }>;
}

export const BYTES_PER_DECIMAL_GB = 1_000_000_000;

export function bytesToDecimalGB(bytes: number): number {
  if (!Number.isFinite(bytes) || bytes <= 0) return 0;
  return Math.round((bytes / BYTES_PER_DECIMAL_GB) * 1000) / 1000;
}

export function getMonthKeyUtc(now: Date = new Date()): string {
  const y = now.getUTCFullYear();
  const m = String(now.getUTCMonth() + 1).padStart(2, '0');
  return `${y}-${m}`;
}

export function getMonthStartUtcIso(now: Date = new Date()): string {
  return new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), 1, 0, 0, 0, 0)).toISOString();
}

export function getNextMonthResetUtcIso(now: Date = new Date()): string {
  return new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth() + 1, 1, 0, 0, 0, 0)).toISOString();
}

export function evaluateQuotaStatus(params: {
  usage: TurnUsageSnapshot;
  thresholds: QuotaThresholds;
  relayEnabled: boolean;
  analyticsStaleOrUnavailable: boolean;
  now?: Date;
}): TurnQuotaStatus {
  const now = params.now ?? new Date();
  const { monthlyLimitGB, warningGB, criticalGB } = params.thresholds;
  const egressGB = bytesToDecimalGB(params.usage.egressBytes);
  const ingressGB = bytesToDecimalGB(params.usage.ingressBytes);
  // Cloudflare Realtime bills primarily on egress; use egressGB as primary meter.
  const usedGB = egressGB;
  const remainingGB = Math.max(
    0,
    Math.round((monthlyLimitGB - usedGB) * 1000) / 1000,
  );

  const hardLimitReached = usedGB >= monthlyLimitGB || !params.relayEnabled;
  const turnAvailable = !hardLimitReached && !params.analyticsStaleOrUnavailable;

  let warningLevel: WarningLevel;
  let reason: string | null = null;

  if (hardLimitReached) {
    warningLevel = 'STOPPED';
    reason =
      'Monthly relay allowance reached. EchoLink has automatically stopped TURN usage to protect your free allowance. Direct connections may still work. Relay service will reset next month.';
  } else if (params.analyticsStaleOrUnavailable) {
    warningLevel = 'STOPPED';
    reason =
      'TURN usage analytics is currently unavailable or stale. New TURN credentials are paused (fail-closed) to protect your free allowance. Direct STUN connections remain permitted.';
  } else if (usedGB >= criticalGB) {
    warningLevel = 'RED';
    reason = `Critical warning: ${usedGB.toFixed(1)} GB of ${monthlyLimitGB} GB monthly relay allowance used.`;
  } else if (usedGB >= warningGB) {
    warningLevel = 'ORANGE';
    reason = `Warning: ${usedGB.toFixed(1)} GB of ${monthlyLimitGB} GB monthly relay allowance used.`;
  } else {
    warningLevel = 'GREEN';
  }

  const byKey: Record<string, { egressGB: number; ingressGB: number }> = {};
  for (const [k, v] of Object.entries(params.usage.byKey)) {
    byKey[k] = {
      egressGB: bytesToDecimalGB(v.egressBytes),
      ingressGB: bytesToDecimalGB(v.ingressBytes),
    };
  }

  return {
    monthlyLimitGB,
    usedGB,
    remainingGB,
    egressGB,
    ingressGB,
    warningLevel,
    turnAvailable,
    relayEnabled: !hardLimitReached,
    reason,
    resetAt: getNextMonthResetUtcIso(now),
    lastUpdatedAt: params.usage.lastUpdatedAt,
    byKey,
  };
}
