CREATE TABLE IF NOT EXISTS recent_documents (
 user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
 document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
 visit_order INTEGER NOT NULL,
 PRIMARY KEY(user_id,document_id)
);
CREATE INDEX IF NOT EXISTS recent_documents_visit_order
 ON recent_documents(user_id,visit_order DESC);
