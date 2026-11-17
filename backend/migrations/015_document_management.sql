CREATE TABLE IF NOT EXISTS document_trash (
 document_id TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
 deleted_by TEXT NOT NULL REFERENCES users(id), deleted_at INTEGER NOT NULL DEFAULT(unixepoch())
);
CREATE TABLE IF NOT EXISTS document_order (
 document_id TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
 space_id TEXT NOT NULL REFERENCES spaces(id) ON DELETE CASCADE,
 position INTEGER NOT NULL CHECK(position>=0)
);
CREATE INDEX IF NOT EXISTS document_order_space ON document_order(space_id,position);
