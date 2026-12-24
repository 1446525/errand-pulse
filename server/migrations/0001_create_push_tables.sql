-- Live Activity push tokens registered by the Errand Pulse app.
CREATE TABLE IF NOT EXISTS live_activity_tokens (
  token TEXT PRIMARY KEY,
  token_type TEXT NOT NULL CHECK (token_type IN ('activity', 'push_to_start')),
  household_id TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_live_activity_tokens_household
  ON live_activity_tokens (household_id, token_type);

-- Short-lived APNs provider tokens (JWT), cached so the Worker reuses one token for a while.
CREATE TABLE IF NOT EXISTS apns_provider_tokens (
  cache_key TEXT PRIMARY KEY,
  provider_token TEXT NOT NULL,
  issued_at INTEGER NOT NULL
);
