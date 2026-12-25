-- EchoLink Phase 1: Cloudflare D1 Location Schema
-- Minimal indexes to conserve D1 free-tier storage and daily write allowance.

CREATE TABLE IF NOT EXISTS location_history (
  id TEXT PRIMARY KEY,
  pair_id TEXT NOT NULL,
  transmitter_user_id TEXT NOT NULL,
  latitude REAL NOT NULL,
  longitude REAL NOT NULL,
  accuracy REAL NOT NULL,
  recorded_at TEXT NOT NULL,
  received_at TEXT NOT NULL
);

-- Single composite index used for both Listener history queries and 30-day retention cleanup.
CREATE INDEX IF NOT EXISTS idx_location_history_pair_time
  ON location_history (pair_id, recorded_at DESC);

CREATE TABLE IF NOT EXISTS location_current (
  pair_id TEXT PRIMARY KEY,
  transmitter_user_id TEXT NOT NULL,
  latitude REAL NOT NULL,
  longitude REAL NOT NULL,
  accuracy REAL NOT NULL,
  recorded_at TEXT NOT NULL,
  received_at TEXT NOT NULL,
  sharing_enabled INTEGER NOT NULL DEFAULT 1
);
