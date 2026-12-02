///|
let pinned_documents_schema : String =
  #|CREATE TABLE IF NOT EXISTS pinned_documents (
  #| user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  #| document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  #| position INTEGER NOT NULL,
  #| PRIMARY KEY(user_id,document_id)
  #|);
  #|CREATE INDEX IF NOT EXISTS pinned_documents_position
  #| ON pinned_documents(user_id,position);

///|
pub(all) enum PinnedDocumentChange {
  Pin(String)
  Unpin(String)
  Move(String, String?)
}

///|
pub fn Store::pinned_documents(
  self : Store,
  user : User,
) -> Array[Document] raise {
  self.db
  .query(
    "SELECT d.*,u.display_name AS author,COALESCE(v.revision,1) AS title_revision FROM pinned_documents p JOIN documents d ON d.id=p.document_id JOIN users u ON u.id=d.author_id LEFT JOIN document_title_versions v ON v.document_id=d.id \{document_access_joins} WHERE p.user_id=?1 AND \{document_access_filter} ORDER BY p.position,p.document_id",
    [Text(user.id)],
  )
  .map(row_document)
}

///|
pub fn Store::update_pinned_documents(
  self : Store,
  user : User,
  change : PinnedDocumentChange,
) -> Array[Document] raise {
  self.db.execute("BEGIN IMMEDIATE", []) |> ignore
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  match change {
    Pin(id) => {
      guard self.document_access(user, id) is Some(_) else {
        raise AccountError::Missing
      }
      self.db.execute(
        "INSERT INTO pinned_documents(user_id,document_id,position) VALUES (?1,?2,COALESCE((SELECT MAX(position) FROM pinned_documents WHERE user_id=?1),-1)+1) ON CONFLICT(user_id,document_id) DO NOTHING",
        [Text(user.id), Text(id)],
      )
      |> ignore
    }
    Unpin(id) =>
      self.db.execute(
        "DELETE FROM pinned_documents WHERE user_id=? AND document_id=?",
        [Text(user.id), Text(id)],
      )
      |> ignore
    Move(id, before) => self.move_pinned_document(user, id, before)
  }
  let documents = self.pinned_documents(user)
  self.db.commit()
  committed = true
  documents
}

///|
fn Store::move_pinned_document(
  self : Store,
  user : User,
  id : String,
  before : String?,
) -> Unit raise {
  let visible : Set[String] = Set::from_array(
    self.pinned_documents(user).map(doc => doc.id),
  )
  guard visible.contains(id) &&
    before.map(target => visible.contains(target)).unwrap_or(true) else {
    raise AccountError::Missing
  }
  guard before != Some(id) else { return }
  let ordered = self.db
    .query(
      "SELECT document_id FROM pinned_documents WHERE user_id=? ORDER BY position,document_id",
      [Text(user.id)],
    )
    .map(row => row.text(0))
  let next = ordered.filter(item => item != id)
  let index = before
    .bind(target => next.search(target))
    .unwrap_or(next.length())
  next.insert(index, id)
  if next != ordered {
    for position, document in next {
      self.db.execute(
        "UPDATE pinned_documents SET position=? WHERE user_id=? AND document_id=?",
        [Int(position), Text(user.id), Text(document)],
      )
      |> ignore
    }
  }
}
