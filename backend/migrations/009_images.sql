-- Additive image representations; document schema activates on first image save.
CREATE TABLE IF NOT EXISTS attachment_images (
  attachment_id TEXT PRIMARY KEY REFERENCES document_attachments(id) ON DELETE CASCADE,
  object_id TEXT NOT NULL REFERENCES attachment_objects(id),
  width INTEGER NOT NULL CHECK (width > 0 AND width <= 16384),
  height INTEGER NOT NULL CHECK (height > 0 AND height <= 16384)
);
