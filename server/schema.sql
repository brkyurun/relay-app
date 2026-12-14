-- Relay server schema (Cloudflare D1 / SQLite).

CREATE TABLE IF NOT EXISTS devices (
  id            TEXT PRIMARY KEY,          -- random UUID
  secret_hash   TEXT NOT NULL,             -- SHA-256 hex of the device's secret key
  chat_id       INTEGER,                   -- Telegram chat, NULL until paired
  chat_name     TEXT,
  created_at    INTEGER NOT NULL,          -- unix seconds
  created_ip    TEXT,                      -- SHA-256 hex of the creating IP, for sign-up rate limits
  last_send_at  INTEGER
);
CREATE INDEX IF NOT EXISTS devices_chat ON devices (chat_id);
CREATE INDEX IF NOT EXISTS devices_ip ON devices (created_ip, created_at);

CREATE TABLE IF NOT EXISTS pairing_codes (
  code        TEXT PRIMARY KEY,
  device_id   TEXT NOT NULL REFERENCES devices (id) ON DELETE CASCADE,
  expires_at  INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS send_log (
  device_id  TEXT NOT NULL,
  sent_at    INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS send_log_device ON send_log (device_id, sent_at);
