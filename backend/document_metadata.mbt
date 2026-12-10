///|
pub(all) enum CreateDocumentResult {
  Created(Document)
  Existing(Document)
  Missing
  Invalid
}

///|
pub(all) enum RenameDocumentResult {
  Renamed(Document)
  Conflict(Document)
  Missing
  Invalid
}

///|
fn valid_title(title : String) -> Bool {
  !title.is_empty() &&
  title.length() <= 200 &&
  title
  .iter()
  .all(ch => {
    let code = ch.to_int()
    code >= 32 &&
    !(code >= 127 && code <= 159) &&
    code != 0x2028 &&
    code != 0x2029
  })
}

///|
/// A user-scoped request key makes a retry after an ambiguous response safe.
/// Metadata, the retry record and the initial canonical CRDT commit together.
pub fn Store::create_document(
  self : Store,
  user : User,
  space_id : String,
  request_id : String,
  title : String,
  folder~ : String? = None,
) -> CreateDocumentResult raise {
  let title = title.trim().to_owned()
  if !valid_title(title) ||
    request_id.length() != 32 ||
    !request_id
    .iter()
    .all(ch => ch.is_ascii_digit() || (ch >= 'a' && ch <= 'f')) {
    return Invalid
  }
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  guard self.space(user, space_id) is Some(_) else { return Missing }
  let previous = self.db.query(
    "SELECT document_id FROM document_create_requests WHERE user_id = ? AND request_id = ?",
    [Text(user.id), Text(request_id)],
  )
  if !previous.is_empty() {
    guard self.document_metadata(user, previous[0].text(0)) is Some(document) &&
      document.space_id == space_id else {
      return Missing
    }
    self.db.commit()
    committed = true
    return Existing(document)
  }
  if folder is Some(id) && self.space_folder(space_id, id) is None {
    return Missing
  }
  guard self.insert_new_document(user, space_id, title, folder) is Some(id) else {
    return Missing
  }
  self.db.execute(
    "INSERT INTO document_create_requests(user_id, request_id, document_id) VALUES (?, ?, ?)",
    [Text(user.id), Text(request_id), Text(id)],
  )
  |> ignore
  guard self.read_or_initialize_document_state(user, id, in_transaction=true)
    is Some(_) else {
    return Missing
  }
  let document = self.document_metadata(user, id).unwrap()
  self.db.commit()
  committed = true
  Created(document)
}

///|
/// Add a document to the workspace inside the caller's transaction.
fn Store::insert_new_document(
  self : Store,
  user : User,
  space_id : String,
  title : String,
  folder : String?,
) -> String? raise {
  let id = "doc-" + random_hex(16)
  let inserted = self.db.execute(
    "INSERT INTO documents(id, space_id, title, summary, author_id) SELECT ?, m.space_id, ?, '', m.user_id FROM space_members m WHERE m.space_id = ? AND m.user_id = ?",
    [Text(id), Text(title), Text(space_id), Text(user.id)],
  )
  guard inserted.rows_affected == 1L else { return None }
  if folder is Some(_) {
    self.set_document_folder(id, folder)
  }
  self.db.execute(
    "UPDATE document_order SET position=position+1 WHERE space_id=?",
    [Text(space_id)],
  )
  |> ignore
  self.db.execute(
    "INSERT INTO document_order(document_id,space_id,position) VALUES (?,?,0)",
    [Text(id), Text(space_id)],
  )
  |> ignore
  Some(id)
}

///|
/// Title revisions are independent of body edits. A matching value acknowledges
/// a lost-response retry; a stale different title never overwrites newer work.
pub fn Store::rename_document(
  self : Store,
  user : User,
  id : String,
  title : String,
  expected_revision : Int32,
) -> RenameDocumentResult raise {
  let title = title.trim().to_owned()
  if !valid_title(title) || expected_revision < 1 {
    return Invalid
  }
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  guard self.document_access(user, id) is Some({ can_edit: true, .. }) &&
    self.document_metadata(user, id) is Some(document) else {
    return Missing
  }
  if document.title == title {
    self.db.commit()
    committed = true
    return Renamed(document)
  }
  if document.title_revision != expected_revision ||
    expected_revision == 2147483647 {
    return Conflict(document)
  }
  self.db.execute(
    "UPDATE documents SET title = ?, updated_at = strftime('%Y-%m-%dT%H:%M:%SZ', 'now') WHERE id = ?",
    [Text(title), Text(id)],
  )
  |> ignore
  self.db.execute(
    "INSERT INTO document_title_versions(document_id, revision) VALUES (?, ?) ON CONFLICT(document_id) DO UPDATE SET revision = excluded.revision",
    [Text(id), Int(expected_revision + 1)],
  )
  |> ignore
  self.db.execute("UPDATE document_search SET title=? WHERE document_id=?", [
    Text(title),
    Text(id),
  ])
  |> ignore
  self.record_document_contribution(id, user)
  let renamed = self.document_metadata(user, id).unwrap()
  self.db.commit()
  committed = true
  Renamed(renamed)
}
