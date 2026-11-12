-- Additive attachment tables; existing document schema versions stay compatible.
CREATE TABLE IF NOT EXISTS attachment_stores (
  id TEXT PRIMARY KEY,
  identity TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS attachment_objects (
  id TEXT PRIMARY KEY,
  storage_id TEXT NOT NULL REFERENCES attachment_stores(id),
  object_key TEXT NOT NULL,
  size INTEGER NOT NULL CHECK (size > 0),
  sha256 TEXT NOT NULL,
  content_type TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  UNIQUE(storage_id, object_key)
);
CREATE TABLE IF NOT EXISTS document_attachments (
  id TEXT PRIMARY KEY,
  document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  creator_id TEXT NOT NULL REFERENCES users(id),
  request_id TEXT NOT NULL,
  filename TEXT NOT NULL,
  size INTEGER NOT NULL CHECK (size > 0),
  sha256 TEXT NOT NULL,
  content_type TEXT NOT NULL,
  status TEXT NOT NULL CHECK (status IN ('pending', 'ready', 'cancelled', 'expired')),
  object_id TEXT REFERENCES attachment_objects(id),
  upload_id TEXT,
  created_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL,
  UNIQUE(document_id, creator_id, request_id),
  CHECK ((status = 'ready') = (object_id IS NOT NULL))
);
CREATE INDEX IF NOT EXISTS attachments_document ON document_attachments(document_id, status);
CREATE INDEX IF NOT EXISTS attachments_creator ON document_attachments(creator_id, status, expires_at);
CREATE TABLE IF NOT EXISTS attachment_upload_attempts (
  id TEXT PRIMARY KEY,
  attachment_id TEXT NOT NULL,
  storage_id TEXT NOT NULL REFERENCES attachment_stores(id),
  object_key TEXT NOT NULL,
  expires_at INTEGER NOT NULL,
  UNIQUE(storage_id, object_key)
);
CREATE INDEX IF NOT EXISTS attachment_attempts_expiry ON attachment_upload_attempts(storage_id, expires_at);
