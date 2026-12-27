-- EchoLink: Server-issued deletion generation for location history & upload fencing.

CREATE TABLE IF NOT EXISTS location_control (
  pair_id TEXT PRIMARY KEY,
  deleted_generation INTEGER NOT NULL DEFAULT 0,
  deleted_at TEXT
);
