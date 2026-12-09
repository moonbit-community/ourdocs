CREATE TABLE IF NOT EXISTS mcp_tokens (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE DEFERRABLE,
  token_hash TEXT NOT NULL UNIQUE,
  label TEXT NOT NULL,
  scopes TEXT NOT NULL CHECK(scopes IN ('read', 'read write')),
  created_at BIGINT NOT NULL DEFAULT (unixepoch()),
  expires_at BIGINT NOT NULL,
  revoked_at BIGINT
);
CREATE INDEX IF NOT EXISTS mcp_tokens_user ON mcp_tokens(user_id, created_at DESC);

CREATE TABLE IF NOT EXISTS mcp_token_spaces (
  token_id TEXT NOT NULL REFERENCES mcp_tokens(id) ON DELETE CASCADE DEFERRABLE,
  space_id TEXT NOT NULL REFERENCES spaces(id) ON DELETE CASCADE DEFERRABLE,
  PRIMARY KEY(token_id, space_id)
);

CREATE TABLE IF NOT EXISTS mcp_write_requests (
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE DEFERRABLE,
  request_id TEXT NOT NULL,
  document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE DEFERRABLE,
  fingerprint TEXT NOT NULL,
  PRIMARY KEY(user_id, request_id)
);
