///|
let schema : String =
  #|CREATE TABLE IF NOT EXISTS spaces (
  #|  id TEXT PRIMARY KEY,
  #|  name TEXT NOT NULL,
  #|  description TEXT NOT NULL
  #|);
  #|CREATE TABLE IF NOT EXISTS users (
  #|  id TEXT PRIMARY KEY,
  #|  username TEXT NOT NULL UNIQUE COLLATE NOCASE,
  #|  display_name TEXT NOT NULL,
  #|  password_hash TEXT NOT NULL,
  #|  main_space_id TEXT NOT NULL,
  #|  FOREIGN KEY (main_space_id, id) REFERENCES space_members(space_id, user_id) DEFERRABLE INITIALLY DEFERRED
  #|);
  #|CREATE TABLE IF NOT EXISTS space_members (
  #|  space_id TEXT NOT NULL REFERENCES spaces(id) ON DELETE CASCADE,
  #|  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  #|  PRIMARY KEY (space_id, user_id)
  #|);
  #|CREATE TABLE IF NOT EXISTS documents (
  #|  id TEXT PRIMARY KEY,
  #|  space_id TEXT NOT NULL REFERENCES spaces(id) ON DELETE CASCADE,
  #|  title TEXT NOT NULL,
  #|  summary TEXT NOT NULL,
  #|  author_id TEXT NOT NULL REFERENCES users(id),
  #|  updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
  #|);
  #|CREATE INDEX IF NOT EXISTS documents_space ON documents(space_id, updated_at DESC, id);
  #|CREATE TABLE IF NOT EXISTS blocks (
  #|  id TEXT PRIMARY KEY,
  #|  document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  #|  kind TEXT NOT NULL CHECK (kind = 'paragraph'),
  #|  position INTEGER NOT NULL CHECK (position >= 0),
  #|  content TEXT NOT NULL,
  #|  UNIQUE(document_id, position)
  #|);
  #|CREATE TABLE IF NOT EXISTS sessions (
  #|  token_hash TEXT PRIMARY KEY,
  #|  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  #|  expires_at INTEGER NOT NULL
  #|);
  #|CREATE INDEX IF NOT EXISTS sessions_expiry ON sessions(expires_at);
  #|CREATE TABLE IF NOT EXISTS document_states (
  #|  document_id TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
  #|  state BLOB NOT NULL,
  #|  schema_version INTEGER NOT NULL CHECK (schema_version IN (1, 2, 3, 4, 5, 6)),
  #|  revision INTEGER NOT NULL CHECK (revision > 0),
  #|  updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
  #|);
  #|CREATE TABLE IF NOT EXISTS document_title_versions (
  #|  document_id TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
  #|  revision INTEGER NOT NULL CHECK (revision > 0)
  #|);
  #|CREATE TABLE IF NOT EXISTS document_create_requests (
  #|  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  #|  request_id TEXT NOT NULL,
  #|  document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  #|  PRIMARY KEY (user_id, request_id)
  #|);

///|
let order_migration : String =
  #|ALTER TABLE document_states RENAME TO document_states_v2;
  #|CREATE TABLE document_states (
  #|  document_id TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
  #|  state BLOB NOT NULL,
  #|  schema_version INTEGER NOT NULL CHECK (schema_version IN (1, 2)),
  #|  revision INTEGER NOT NULL CHECK (revision > 0),
  #|  updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
  #|);
  #|INSERT INTO document_states SELECT * FROM document_states_v2;
  #|DROP TABLE document_states_v2;
  #|PRAGMA user_version = 3;

///|
let list_migration : String =
  #|ALTER TABLE document_states RENAME TO document_states_v3;
  #|CREATE TABLE document_states (
  #|  document_id TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
  #|  state BLOB NOT NULL,
  #|  schema_version INTEGER NOT NULL CHECK (schema_version IN (1, 2, 3)),
  #|  revision INTEGER NOT NULL CHECK (revision > 0),
  #|  updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
  #|);
  #|INSERT INTO document_states SELECT * FROM document_states_v3;
  #|DROP TABLE document_states_v3;
  #|PRAGMA user_version = 4;

///|
let nested_list_migration : String =
  #|ALTER TABLE document_states RENAME TO document_states_v4;
  #|CREATE TABLE document_states (
  #|  document_id TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
  #|  state BLOB NOT NULL,
  #|  schema_version INTEGER NOT NULL CHECK (schema_version IN (1, 2, 3, 4)),
  #|  revision INTEGER NOT NULL CHECK (revision > 0),
  #|  updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
  #|);
  #|INSERT INTO document_states SELECT * FROM document_states_v4;
  #|DROP TABLE document_states_v4;
  #|PRAGMA user_version = 5;

///|
let code_migration : String =
  #|ALTER TABLE document_states RENAME TO document_states_v5;
  #|CREATE TABLE document_states (
  #|  document_id TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
  #|  state BLOB NOT NULL,
  #|  schema_version INTEGER NOT NULL CHECK (schema_version IN (1, 2, 3, 4, 5)),
  #|  revision INTEGER NOT NULL CHECK (revision > 0),
  #|  updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
  #|);
  #|INSERT INTO document_states SELECT * FROM document_states_v5;
  #|DROP TABLE document_states_v5;
  #|PRAGMA user_version = 6;

///|
let divider_migration : String =
  #|ALTER TABLE document_states RENAME TO document_states_v6;
  #|CREATE TABLE document_states (
  #|  document_id TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
  #|  state BLOB NOT NULL,
  #|  schema_version INTEGER NOT NULL CHECK (schema_version IN (1, 2, 3, 4, 5, 6)),
  #|  revision INTEGER NOT NULL CHECK (revision > 0),
  #|  updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
  #|);
  #|INSERT INTO document_states SELECT * FROM document_states_v6;
  #|DROP TABLE document_states_v6;
  #|PRAGMA user_version = 7;
