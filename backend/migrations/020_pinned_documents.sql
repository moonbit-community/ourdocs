CREATE TABLE IF NOT EXISTS pinned_documents (
 user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
 document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
 position INTEGER NOT NULL,
 PRIMARY KEY(user_id,document_id)
);
CREATE INDEX IF NOT EXISTS pinned_documents_position
 ON pinned_documents(user_id,position);
