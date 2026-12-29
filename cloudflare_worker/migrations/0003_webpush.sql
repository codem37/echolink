CREATE TABLE IF NOT EXISTS webpush_pair_codes (
  code_hash TEXT PRIMARY KEY,
  pair_id TEXT NOT NULL,
  uid TEXT NOT NULL,
  expires_at_ms INTEGER NOT NULL,
  used_at_ms INTEGER
);

CREATE INDEX IF NOT EXISTS idx_webpush_codes_expires
  ON webpush_pair_codes (expires_at_ms);

CREATE TABLE IF NOT EXISTS webpush_subscriptions (
  pair_id TEXT NOT NULL,
  uid TEXT NOT NULL,
  endpoint TEXT NOT NULL,
  p256dh TEXT NOT NULL,
  auth TEXT NOT NULL,
  manage_token_hash TEXT NOT NULL,
  active INTEGER NOT NULL DEFAULT 1,
  updated_at_ms INTEGER NOT NULL,
  PRIMARY KEY (pair_id, uid)
);
