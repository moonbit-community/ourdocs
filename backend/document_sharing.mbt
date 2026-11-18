///|
let document_sharing_schema : String =
  #|CREATE TABLE IF NOT EXISTS document_share_links (
  #| id TEXT PRIMARY KEY, document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  #| token_hash TEXT NOT NULL UNIQUE, role TEXT NOT NULL CHECK(role IN ('viewer','editor')),
  #| created_at INTEGER NOT NULL DEFAULT(unixepoch())
  #|);
  #|CREATE INDEX IF NOT EXISTS document_share_links_document ON document_share_links(document_id);
  #|CREATE TABLE IF NOT EXISTS document_share_grants (
  #| document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  #| user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  #| role TEXT NOT NULL CHECK(role IN ('viewer','editor')), PRIMARY KEY(document_id,user_id)
  #|);
  #|CREATE INDEX IF NOT EXISTS document_share_grants_user ON document_share_grants(user_id);

///|
#derive(ToJson)
pub(all) struct DocumentAccess {
  can_edit : Bool
  can_share : Bool
  shared_only : Bool
}

///|
pub fn Store::document_access(
  self : Store,
  user : User,
  id : String,
) -> DocumentAccess? raise {
  let rows = self.db.query(
    "SELECT d.author_id, m.user_id IS NOT NULL AS member, COALESCE(g.role,'') AS grant_role FROM documents d LEFT JOIN space_members m ON m.space_id=d.space_id AND m.user_id=? LEFT JOIN document_share_grants g ON g.document_id=d.id AND g.user_id=? WHERE d.id=? AND (m.user_id IS NOT NULL OR g.user_id IS NOT NULL) AND NOT EXISTS(SELECT 1 FROM document_trash t WHERE t.document_id=d.id)",
    [Text(user.id), Text(user.id), Text(id)],
  )
  guard rows is [row] else { return None }
  let in_space = row.int_by("member") == 1
  Some({
    can_edit: in_space || row.text_by("grant_role") == "editor",
    can_share: in_space && row.text_by("author_id") == user.id,
    shared_only: !in_space,
  })
}

///|
pub fn Store::shared_documents(
  self : Store,
  user : User,
) -> Array[Document] raise {
  self.db
  .query(
    "SELECT d.*, u.display_name AS author, COALESCE(v.revision,1) AS title_revision FROM document_share_grants g JOIN documents d ON d.id=g.document_id JOIN users u ON u.id=d.author_id LEFT JOIN document_title_versions v ON v.document_id=d.id WHERE g.user_id=? AND d.author_id<>? AND NOT EXISTS(SELECT 1 FROM document_trash t WHERE t.document_id=d.id) ORDER BY d.updated_at DESC,d.id",
    [Text(user.id), Text(user.id)],
  )
  .map(row_document)
}

///|
fn Store::require_share_owner(
  self : Store,
  user : User,
  id : String,
) -> Unit raise {
  match self.document_access(user, id) {
    None => raise AccountError::Missing
    Some(access) => if !access.can_share { raise AccountError::Forbidden }
  }
}

///|
pub fn Store::document_shares(
  self : Store,
  user : User,
  id : String,
) -> Json raise {
  self.require_share_owner(user, id)
  let links : Array[Json] = self.db
    .query(
      "SELECT id, role FROM document_share_links WHERE document_id=? ORDER BY created_at DESC,rowid DESC",
      [Text(id)],
    )
    .map(row => { "id": Json(row.text(0)), "role": Json(row.text(1)) })
  let people : Array[Json] = self.db
    .query(
      "SELECT u.id,u.display_name,g.role FROM document_share_grants g JOIN users u ON u.id=g.user_id WHERE g.document_id=? ORDER BY u.display_name,u.id",
      [Text(id)],
    )
    .map(row => {
      "id": Json(row.text(0)),
      "name": Json(row.text(1)),
      "role": Json(row.text(2)),
    })
  { "links": Json(links), "people": Json(people) }
}

///|
pub fn Store::create_document_share(
  self : Store,
  user : User,
  id : String,
  role : String,
) -> Json raise {
  self.require_share_owner(user, id)
  guard role == "viewer" || role == "editor" else {
    raise AccountError::Invalid("role")
  }
  let link = random_hex(16)
  let token = random_hex(32)
  self.db.execute(
    "INSERT INTO document_share_links(id,document_id,token_hash,role) VALUES (?,?,?,?)",
    [Text(link), Text(id), Text(token_hash(token)), Text(role)],
  )
  |> ignore
  { "id": Json(link), "token": Json(token), "role": Json(role) }
}

///|
pub fn Store::claim_document_share(
  self : Store,
  user : User,
  token : String,
) -> String raise {
  guard attachment_hex(token, 64) else { raise AccountError::Missing }
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  let links = self.db.query(
    "SELECT l.document_id,l.role,d.author_id FROM document_share_links l JOIN documents d ON d.id=l.document_id WHERE l.token_hash=? AND NOT EXISTS(SELECT 1 FROM document_trash t WHERE t.document_id=d.id)",
    [Text(token_hash(token))],
  )
  guard links is [link] else { raise AccountError::Missing }
  let id = link.text(0)
  if link.text(2) != user.id {
    self.db.execute(
      "INSERT INTO document_share_grants(document_id,user_id,role) VALUES (?,?,?) ON CONFLICT(document_id,user_id) DO UPDATE SET role='editor' WHERE excluded.role='editor'",
      [Text(id), Text(user.id), Text(link.text(1))],
    )
    |> ignore
  } else if self.document_access(user, id) is None {
    raise AccountError::Missing
  }
  self.db.commit()
  committed = true
  id
}

///|
pub fn Store::disable_document_share(
  self : Store,
  user : User,
  id : String,
  link : String,
) -> Unit raise {
  self.require_share_owner(user, id)
  self.db.execute(
    "DELETE FROM document_share_links WHERE document_id=? AND id=?",
    [Text(id), Text(link)],
  )
  |> ignore
}

///|
pub fn Store::remove_document_share(
  self : Store,
  user : User,
  id : String,
  person : String,
) -> Unit raise {
  self.require_share_owner(user, id)
  self.db.execute(
    "DELETE FROM document_share_grants WHERE document_id=? AND user_id=?",
    [Text(id), Text(person)],
  )
  |> ignore
}

///|
pub extend DocumentAccess with ToJson::{to_json}
