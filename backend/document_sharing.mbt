///|
let document_sharing_schema : String =
  #|CREATE TABLE IF NOT EXISTS document_share_links (
  #| id TEXT PRIMARY KEY, document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  #| token_hash TEXT NOT NULL UNIQUE, role TEXT NOT NULL CHECK(role IN ('viewer','editor')),
  #| created_at INTEGER NOT NULL DEFAULT(unixepoch())
  #|);
  #|CREATE INDEX IF NOT EXISTS document_share_links_document ON document_share_links(document_id);
  #|CREATE TABLE IF NOT EXISTS document_space_join_links (
  #| id TEXT PRIMARY KEY, document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  #| space_id TEXT NOT NULL REFERENCES spaces(id) ON DELETE CASCADE,
  #| token_hash TEXT NOT NULL UNIQUE, created_at INTEGER NOT NULL DEFAULT(unixepoch())
  #|);
  #|CREATE INDEX IF NOT EXISTS document_space_join_links_document ON document_space_join_links(document_id);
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
let document_access_joins = "LEFT JOIN space_members m ON m.space_id=d.space_id AND m.user_id=?1 LEFT JOIN document_share_grants g ON g.document_id=d.id AND g.user_id=?1"

///|
let document_access_filter = "(m.user_id IS NOT NULL OR g.user_id IS NOT NULL) AND NOT EXISTS(SELECT 1 FROM document_trash t WHERE t.document_id=d.id)"

///|
pub fn Store::document_access(
  self : Store,
  user : User,
  id : String,
) -> DocumentAccess? raise {
  let rows = self.db.query(
    "SELECT d.author_id, m.user_id IS NOT NULL AS member, COALESCE(g.role,'') AS grant_role FROM documents d \{document_access_joins} WHERE d.id=?2 AND \{document_access_filter}",
    [Text(user.id), Text(id)],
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
    "SELECT d.*, u.display_name AS author, COALESCE(v.revision,1) AS title_revision FROM document_share_grants g JOIN documents d ON d.id=g.document_id JOIN users u ON u.id=d.author_id LEFT JOIN document_title_versions v ON v.document_id=d.id WHERE g.user_id=? AND d.author_id<>g.user_id AND NOT EXISTS(SELECT 1 FROM space_members m WHERE m.space_id=d.space_id AND m.user_id=g.user_id) AND NOT EXISTS(SELECT 1 FROM document_trash t WHERE t.document_id=d.id) ORDER BY d.updated_at DESC,d.id",
    [Text(user.id)],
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
fn Store::document_invitation_space(
  self : Store,
  user : User,
  document : String,
) -> String? raise {
  self.db
  .query(
    "SELECT d.space_id FROM documents d JOIN space_owners o ON o.space_id=d.space_id AND o.user_id=d.author_id JOIN space_members m ON m.space_id=o.space_id AND m.user_id=o.user_id WHERE d.id=? AND o.user_id=? AND NOT EXISTS(SELECT 1 FROM document_trash t WHERE t.document_id=d.id)",
    [Text(document), Text(user.id)],
  )
  .get(0)
  .map(row => row.text(0))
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
      "SELECT id,role,created_at,rowid FROM document_share_links WHERE document_id=? UNION ALL SELECT id,'space_member',created_at,rowid FROM document_space_join_links WHERE document_id=? ORDER BY created_at DESC,rowid DESC,id DESC",
      [Text(id), Text(id)],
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
  {
    "links": Json(links),
    "people": Json(people),
    "can_invite": Json(self.document_invitation_space(user, id) is Some(_)),
  }
}

///|
pub fn Store::create_document_share(
  self : Store,
  user : User,
  id : String,
  role : String,
) -> Json raise {
  self.require_share_owner(user, id)
  guard role == "viewer" || role == "editor" || role == "space_member" else {
    raise AccountError::Invalid("role")
  }
  let link = random_hex(16)
  let token = random_hex(32)
  let hash = token_hash(token)
  if role == "space_member" {
    self.db.begin()
    let mut committed = false
    defer (if !committed { self.db.rollback() catch { _ => () } })
    guard self.document_invitation_space(user, id) is Some(space) else {
      raise AccountError::Forbidden
    }
    self.db.execute(
      "INSERT INTO document_space_join_links(id,document_id,space_id,token_hash) VALUES (?,?,?,?)",
      [Text(link), Text(id), Text(space), Text(hash)],
    )
    |> ignore
    self.db.commit()
    committed = true
  } else {
    self.db.execute(
      "INSERT INTO document_share_links(id,document_id,token_hash,role) VALUES (?,?,?,?)",
      [Text(link), Text(id), Text(hash), Text(role)],
    )
    |> ignore
  }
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
    self.grant_document_share(id, user.id, link.text(1))
  } else if self.document_access(user, id) is None {
    raise AccountError::Missing
  }
  self.db.commit()
  committed = true
  id
}

///|
fn Store::grant_document_share(
  self : Store,
  document : String,
  user : String,
  role : String,
) -> Unit raise {
  self.db.execute(
    "INSERT INTO document_share_grants(document_id,user_id,role) VALUES (?,?,?) ON CONFLICT(document_id,user_id) DO UPDATE SET role='editor' WHERE excluded.role='editor'",
    [Text(document), Text(user), Text(role)],
  )
  |> ignore
}

///|
/// Grant document viewing on entry and require a separate membership claim.
pub fn Store::claim_document_space_share(
  self : Store,
  user : User,
  token : String,
  join_space : Bool,
) -> Json? raise {
  guard attachment_hex(token, 64) else { return None }
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  let links = self.db.query(
    "SELECT d.id,s.id,s.name,m.user_id IS NOT NULL FROM document_space_join_links l JOIN documents d ON d.id=l.document_id AND d.space_id=l.space_id JOIN spaces s ON s.id=l.space_id JOIN space_owners o ON o.space_id=s.id AND o.user_id=d.author_id JOIN space_members owner ON owner.space_id=o.space_id AND owner.user_id=o.user_id LEFT JOIN space_members m ON m.space_id=s.id AND m.user_id=? WHERE l.token_hash=? AND NOT EXISTS(SELECT 1 FROM document_trash t WHERE t.document_id=d.id)",
    [Text(user.id), Text(token_hash(token))],
  )
  guard links is [link] else { return None }
  let document = link.text(0)
  let space = link.text(1)
  let in_space = link.int(3) == 1
  let may_join = user.may_join_space(space)
  let result : Json = if !in_space && !join_space {
    self.grant_document_share(document, user.id, "viewer")
    if may_join {
      { "id": Json(document), "invited_space": Json(link.text(2)) }
    } else {
      { "id": Json(document) }
    }
  } else {
    if !in_space {
      guard may_join else { raise AccountError::Forbidden }
      self.db.execute(
        "INSERT INTO space_members(space_id,user_id) VALUES (?,?) ON CONFLICT(space_id,user_id) DO NOTHING",
        [Text(space), Text(user.id)],
      )
      |> ignore
    }
    { "id": Json(document), "space_id": Json(space) }
  }
  self.db.commit()
  committed = true
  Some(result)
}

///|
pub fn Store::disable_document_share(
  self : Store,
  user : User,
  id : String,
  link : String,
) -> Unit raise {
  self.require_share_owner(user, id)
  let removed = self.db.execute(
    "DELETE FROM document_share_links WHERE document_id=? AND id=?",
    [Text(id), Text(link)],
  )
  if removed.rows_affected == 0L {
    self.db.execute(
      "DELETE FROM document_space_join_links WHERE document_id=? AND id=?",
      [Text(id), Text(link)],
    )
    |> ignore
  }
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
