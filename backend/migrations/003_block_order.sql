BEGIN IMMEDIATE;
ALTER TABLE document_states RENAME TO document_states_v2;
CREATE TABLE document_states (
  document_id TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
  state BLOB NOT NULL,
  schema_version INTEGER NOT NULL CHECK (schema_version IN (1, 2)),
  revision INTEGER NOT NULL CHECK (revision > 0),
  updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
);
INSERT INTO document_states SELECT * FROM document_states_v2;
DROP TABLE document_states_v2;
PRAGMA user_version = 3;
COMMIT;
