-- Freeze the current order for documents that do not have a position yet.
-- Existing manual positions, including trashed documents, are preserved.
INSERT INTO document_order(document_id, space_id, position)
SELECT d.id, d.space_id,
       COALESCE(o.next_position, 0)
         + ROW_NUMBER() OVER (PARTITION BY d.space_id ORDER BY d.updated_at DESC, d.id) - 1
FROM documents d
LEFT JOIN (
  SELECT space_id, MAX(position) + 1 AS next_position
  FROM document_order
  GROUP BY space_id
) o ON o.space_id = d.space_id
WHERE NOT EXISTS (
  SELECT 1 FROM document_order existing WHERE existing.document_id = d.id
);
