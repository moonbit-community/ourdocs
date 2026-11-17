///|
/// Account features are additive; existing demo identities and document schema
/// activation remain untouched. Ownership is separate from membership.
let accounts_schema : String =
  #|CREATE TABLE IF NOT EXISTS space_order (
  #| user_id TEXT NOT NULL, space_id TEXT NOT NULL, position INTEGER NOT NULL CHECK(position>=0),
  #| PRIMARY KEY(user_id,space_id),
  #| FOREIGN KEY(space_id,user_id) REFERENCES space_members(space_id,user_id) ON DELETE CASCADE
  #|);
  #|CREATE TABLE IF NOT EXISTS account_profiles (
  #| user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  #| email TEXT NOT NULL UNIQUE COLLATE NOCASE, verified_at INTEGER NOT NULL
  #|);
  #|CREATE TABLE IF NOT EXISTS personal_spaces (
  #| user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  #| space_id TEXT NOT NULL UNIQUE REFERENCES spaces(id) ON DELETE CASCADE
  #|);
  #|CREATE TABLE IF NOT EXISTS space_owners (
  #| space_id TEXT PRIMARY KEY REFERENCES spaces(id) ON DELETE CASCADE,
  #| user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE
  #|);
  #|CREATE TABLE IF NOT EXISTS account_challenges (
  #| id TEXT PRIMARY KEY, purpose TEXT NOT NULL CHECK(purpose IN ('register','reset')),
  #| email TEXT NOT NULL, user_id TEXT REFERENCES users(id), username TEXT NOT NULL DEFAULT '',
  #| display_name TEXT NOT NULL DEFAULT '', password_hash TEXT NOT NULL DEFAULT '',
  #| token_hash TEXT NOT NULL UNIQUE, created_at INTEGER NOT NULL DEFAULT (unixepoch()),
  #| expires_at INTEGER NOT NULL, used_at INTEGER
  #|);
  #|CREATE INDEX IF NOT EXISTS account_challenges_email ON account_challenges(email, purpose, created_at);
  #|CREATE TABLE IF NOT EXISTS account_limits (
  #| key TEXT PRIMARY KEY, count INTEGER NOT NULL, reset_at INTEGER NOT NULL
  #|);
  #|CREATE TABLE IF NOT EXISTS space_create_requests (
  #| user_id TEXT NOT NULL REFERENCES users(id), request_id TEXT NOT NULL,
  #| space_id TEXT NOT NULL REFERENCES spaces(id), PRIMARY KEY(user_id, request_id)
  #|);
  #|CREATE TABLE IF NOT EXISTS space_invitations (
  #| id TEXT PRIMARY KEY, space_id TEXT NOT NULL REFERENCES spaces(id) ON DELETE CASCADE,
  #| inviter_id TEXT NOT NULL REFERENCES users(id), email TEXT NOT NULL COLLATE NOCASE,
  #| token_hash TEXT NOT NULL UNIQUE, status TEXT NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','accepted','revoked')),
  #| created_at INTEGER NOT NULL DEFAULT(unixepoch()), expires_at INTEGER NOT NULL, accepted_by TEXT REFERENCES users(id)
  #|);
  #|CREATE INDEX IF NOT EXISTS invitations_space ON space_invitations(space_id, created_at);
  #|CREATE TABLE IF NOT EXISTS account_email_outbox (
  #| id TEXT PRIMARY KEY, recipient TEXT NOT NULL, subject TEXT NOT NULL, body TEXT NOT NULL,
  #| purpose TEXT NOT NULL, reference TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'pending',
  #| attempts INTEGER NOT NULL DEFAULT 0, next_attempt INTEGER NOT NULL DEFAULT(unixepoch()),
  #| created_at INTEGER NOT NULL DEFAULT(unixepoch()), sent_at INTEGER
  #|);
