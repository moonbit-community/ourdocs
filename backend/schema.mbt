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
  #|CREATE TABLE IF NOT EXISTS document_contributors (
  #|  document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  #|  user_id TEXT NOT NULL REFERENCES users(id),
  #|  position INTEGER NOT NULL CHECK (position > 0),
  #|  PRIMARY KEY (document_id, position),
  #|  UNIQUE (document_id, user_id)
  #|);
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
  #|  schema_version INTEGER NOT NULL CHECK (schema_version BETWEEN 1 AND 16),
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

///|
let attachment_schema : String =
  #|CREATE TABLE IF NOT EXISTS attachment_stores (
  #|  id TEXT PRIMARY KEY,
  #|  identity TEXT NOT NULL
  #|);
  #|CREATE TABLE IF NOT EXISTS attachment_objects (
  #|  id TEXT PRIMARY KEY,
  #|  storage_id TEXT NOT NULL REFERENCES attachment_stores(id),
  #|  object_key TEXT NOT NULL,
  #|  size INTEGER NOT NULL CHECK (size > 0),
  #|  sha256 TEXT NOT NULL,
  #|  content_type TEXT NOT NULL,
  #|  created_at INTEGER NOT NULL,
  #|  UNIQUE(storage_id, object_key)
  #|);
  #|CREATE TABLE IF NOT EXISTS document_attachments (
  #|  id TEXT PRIMARY KEY,
  #|  document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  #|  creator_id TEXT NOT NULL REFERENCES users(id),
  #|  request_id TEXT NOT NULL,
  #|  filename TEXT NOT NULL,
  #|  size INTEGER NOT NULL CHECK (size > 0),
  #|  sha256 TEXT NOT NULL,
  #|  content_type TEXT NOT NULL,
  #|  status TEXT NOT NULL CHECK (status IN ('pending', 'ready', 'cancelled', 'expired')),
  #|  object_id TEXT REFERENCES attachment_objects(id),
  #|  upload_id TEXT,
  #|  created_at INTEGER NOT NULL,
  #|  expires_at INTEGER NOT NULL,
  #|  UNIQUE(document_id, creator_id, request_id),
  #|  CHECK ((status = 'ready') = (object_id IS NOT NULL))
  #|);
  #|CREATE INDEX IF NOT EXISTS attachments_document ON document_attachments(document_id, status);
  #|CREATE INDEX IF NOT EXISTS attachments_creator ON document_attachments(creator_id, status, expires_at);
  #|CREATE TABLE IF NOT EXISTS attachment_upload_attempts (
  #|  id TEXT PRIMARY KEY,
  #|  attachment_id TEXT NOT NULL,
  #|  storage_id TEXT NOT NULL REFERENCES attachment_stores(id),
  #|  object_key TEXT NOT NULL,
  #|  expires_at INTEGER NOT NULL,
  #|  UNIQUE(storage_id, object_key)
  #|);
  #|CREATE INDEX IF NOT EXISTS attachment_attempts_expiry ON attachment_upload_attempts(storage_id, expires_at);
  #|CREATE TABLE IF NOT EXISTS attachment_images (
  #|  attachment_id TEXT PRIMARY KEY REFERENCES document_attachments(id) ON DELETE CASCADE,
  #|  object_id TEXT NOT NULL REFERENCES attachment_objects(id),
  #|  width INTEGER NOT NULL CHECK (width > 0 AND width <= 16384),
  #|  height INTEGER NOT NULL CHECK (height > 0 AND height <= 16384)
  #|);

///|
let image_migration : String =
  #|ALTER TABLE document_states RENAME TO document_states_v7;
  #|CREATE TABLE document_states (
  #|  document_id TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
  #|  state BLOB NOT NULL,
  #|  schema_version INTEGER NOT NULL CHECK (schema_version IN (1, 2, 3, 4, 5, 6, 7)),
  #|  revision INTEGER NOT NULL CHECK (revision > 0),
  #|  updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
  #|);
  #|INSERT INTO document_states SELECT * FROM document_states_v7;
  #|DROP TABLE document_states_v7;
  #|PRAGMA user_version = 8;

///|
let table_migration : String =
  #|ALTER TABLE document_states RENAME TO document_states_v8;
  #|CREATE TABLE document_states (
  #|  document_id TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
  #|  state BLOB NOT NULL,
  #|  schema_version INTEGER NOT NULL CHECK (schema_version IN (1,2,3,4,5,6,7,8)),
  #|  revision INTEGER NOT NULL CHECK (revision > 0),
  #|  updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
  #|);
  #|INSERT INTO document_states SELECT * FROM document_states_v8;
  #|DROP TABLE document_states_v8;
  #|PRAGMA user_version = 9;

///|
let todo_migration : String =
  #|ALTER TABLE document_states RENAME TO document_states_v9;
  #|CREATE TABLE document_states (
  #|  document_id TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
  #|  state BLOB NOT NULL,
  #|  schema_version INTEGER NOT NULL CHECK (schema_version IN (1,2,3,4,5,6,7,8,9)),
  #|  revision INTEGER NOT NULL CHECK (revision > 0),
  #|  updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
  #|);
  #|INSERT INTO document_states SELECT * FROM document_states_v9;
  #|DROP TABLE document_states_v9;
  #|PRAGMA user_version = 10;

///|
let heading4_migration : String =
  #|ALTER TABLE document_states RENAME TO document_states_v10;
  #|CREATE TABLE document_states (
  #|  document_id TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
  #|  state BLOB NOT NULL,
  #|  schema_version INTEGER NOT NULL CHECK (schema_version IN (1,2,3,4,5,6,7,8,9,10)),
  #|  revision INTEGER NOT NULL CHECK (revision > 0),
  #|  updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
  #|);
  #|INSERT INTO document_states SELECT * FROM document_states_v10;
  #|DROP TABLE document_states_v10;
  #|PRAGMA user_version = 11;

///|
let mention_migration : String =
  #|ALTER TABLE document_states RENAME TO document_states_v11;
  #|CREATE TABLE document_states (
  #|  document_id TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
  #|  state BLOB NOT NULL,
  #|  schema_version INTEGER NOT NULL CHECK (schema_version IN (1,2,3,4,5,6,7,8,9,10,11)),
  #|  revision INTEGER NOT NULL CHECK (revision > 0),
  #|  updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
  #|);
  #|INSERT INTO document_states SELECT * FROM document_states_v11;
  #|DROP TABLE document_states_v11;
  #|PRAGMA user_version = 12;

///|
let todo_due_migration : String =
  #|ALTER TABLE document_states RENAME TO document_states_v12;
  #|CREATE TABLE document_states (
  #|  document_id TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
  #|  state BLOB NOT NULL,
  #|  schema_version INTEGER NOT NULL CHECK (schema_version BETWEEN 1 AND 12),
  #|  revision INTEGER NOT NULL CHECK (revision > 0),
  #|  updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
  #|);
  #|INSERT INTO document_states SELECT * FROM document_states_v12;
  #|DROP TABLE document_states_v12;
  #|PRAGMA user_version = 13;

///|
let code_languages_migration : String =
  #|ALTER TABLE document_states RENAME TO document_states_v13;
  #|CREATE TABLE document_states (
  #|  document_id TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
  #|  state BLOB NOT NULL,
  #|  schema_version INTEGER NOT NULL CHECK (schema_version BETWEEN 1 AND 13),
  #|  revision INTEGER NOT NULL CHECK (revision > 0),
  #|  updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
  #|);
  #|INSERT INTO document_states SELECT * FROM document_states_v13;
  #|DROP TABLE document_states_v13;
  #|PRAGMA user_version = 14;

///|
let math_schema_migration : String =
  #|ALTER TABLE document_states RENAME TO document_states_v14;
  #|CREATE TABLE document_states (
  #|  document_id TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
  #|  state BLOB NOT NULL,
  #|  schema_version INTEGER NOT NULL CHECK (schema_version BETWEEN 1 AND 14),
  #|  revision INTEGER NOT NULL CHECK (revision > 0),
  #|  updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
  #|);
  #|INSERT INTO document_states SELECT * FROM document_states_v14;
  #|DROP TABLE document_states_v14;
  #|PRAGMA user_version = 15;

///|
let math_block_schema_migration : String =
  #|ALTER TABLE document_states RENAME TO document_states_v15;
  #|CREATE TABLE document_states (
  #|  document_id TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
  #|  state BLOB NOT NULL,
  #|  schema_version INTEGER NOT NULL CHECK (schema_version BETWEEN 1 AND 15),
  #|  revision INTEGER NOT NULL CHECK (revision > 0),
  #|  updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
  #|);
  #|INSERT INTO document_states SELECT * FROM document_states_v15;
  #|DROP TABLE document_states_v15;
  #|PRAGMA user_version = 16;

///|
let attachment_block_migration : String =
  #|ALTER TABLE document_states RENAME TO document_states_v16;
  #|CREATE TABLE document_states (
  #|  document_id TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
  #|  state BLOB NOT NULL,
  #|  schema_version INTEGER NOT NULL CHECK (schema_version BETWEEN 1 AND 16),
  #|  revision INTEGER NOT NULL CHECK (revision > 0),
  #|  updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
  #|);
  #|INSERT INTO document_states SELECT * FROM document_states_v16;
  #|DROP TABLE document_states_v16;
  #|PRAGMA user_version = 17;
