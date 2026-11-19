ALTER TABLE document_states RENAME TO document_states_v11;
CREATE TABLE document_states (
  document_id TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
  state BLOB NOT NULL,
  schema_version INTEGER NOT NULL CHECK (schema_version IN (1,2,3,4,5,6,7,8,9,10,11)),
  revision INTEGER NOT NULL CHECK (revision > 0),
  updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
);
INSERT INTO document_states SELECT * FROM document_states_v11;
DROP TABLE document_states_v11;
PRAGMA user_version = 12;
