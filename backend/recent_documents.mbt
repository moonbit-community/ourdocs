///|
let recent_documents_schema : String =
  #|CREATE TABLE IF NOT EXISTS recent_documents (
  #| user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  #| document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  #| visit_order INTEGER NOT NULL,
  #| PRIMARY KEY(user_id,document_id)
  #|);
  #|CREATE INDEX IF NOT EXISTS recent_documents_visit_order
  #| ON recent_documents(user_id,visit_order DESC);

///|
let recent_document_limit = 30

///|
#derive(ToJson)
pub(all) struct RecentDocument {
  id : String
  title : String
}

///|
pub fn Store::recent_documents(
  self : Store,
  user : User,
) -> Array[RecentDocument] raise {
  self.db
  .query(
    "SELECT d.id,d.title FROM recent_documents r JOIN documents d ON d.id=r.document_id \{document_access_joins} WHERE r.user_id=?1 AND \{document_access_filter} ORDER BY r.visit_order DESC LIMIT ?2",
    [Text(user.id), Int(recent_document_limit)],
  )
  .map(row => { id: row.text(0), title: row.text(1), })
}

///|
pub fn Store::record_recent_document(
  self : Store,
  user : User,
  id : String,
) -> Array[RecentDocument] raise {
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  // Authorize and assign the next visit order in the same write, including ties
  // from multiple browser sessions opening documents within one clock tick.
  let result = self.db.execute(
    "INSERT INTO recent_documents(user_id,document_id,visit_order) SELECT ?1,d.id,COALESCE((SELECT MAX(visit_order) FROM recent_documents WHERE user_id=?1),0)+1 FROM documents d \{document_access_joins} WHERE d.id=?2 AND \{document_access_filter} ON CONFLICT(user_id,document_id) DO UPDATE SET visit_order=excluded.visit_order",
    [Text(user.id), Text(id)],
  )
  guard result.rows_affected == 1L else { raise AccountError::Missing }
  self.db.execute(
    "DELETE FROM recent_documents WHERE user_id=?1 AND visit_order<=(SELECT visit_order FROM recent_documents WHERE user_id=?1 ORDER BY visit_order DESC LIMIT 1 OFFSET ?2)",
    [Text(user.id), Int(recent_document_limit)],
  )
  |> ignore
  let documents = self.recent_documents(user)
  self.db.commit()
  committed = true
  documents
}

///|
pub fn Store::import_recent_documents(
  self : Store,
  user : User,
  ids : Array[String],
) -> Array[RecentDocument] raise {
  guard ids.length() <= recent_document_limit else {
    raise AccountError::Invalid("recentDocuments")
  }
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  // Keep server visits ahead of legacy browser history. The imported IDs are
  // already newest first, so add them below the oldest entry in that order.
  for id in ids {
    self.db.execute(
      "INSERT INTO recent_documents(user_id,document_id,visit_order) SELECT ?1,d.id,COALESCE((SELECT MIN(visit_order) FROM recent_documents WHERE user_id=?1),1)-1 FROM documents d \{document_access_joins} WHERE d.id=?2 AND \{document_access_filter} AND (SELECT COUNT(*) FROM recent_documents WHERE user_id=?1)<?3 ON CONFLICT(user_id,document_id) DO NOTHING",
      [Text(user.id), Text(id), Int(recent_document_limit)],
    )
    |> ignore
  }
  let documents = self.recent_documents(user)
  self.db.commit()
  committed = true
  documents
}
