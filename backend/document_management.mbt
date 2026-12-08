///|
let document_management_schema : String =
  #|CREATE TABLE IF NOT EXISTS document_trash (
  #| document_id TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
  #| deleted_by TEXT NOT NULL REFERENCES users(id), deleted_at INTEGER NOT NULL DEFAULT(unixepoch())
  #|);
  #|CREATE TABLE IF NOT EXISTS document_order (
  #| document_id TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
  #| space_id TEXT NOT NULL REFERENCES spaces(id) ON DELETE CASCADE,
  #| position INTEGER NOT NULL CHECK(position>=0)
  #|);
  #|CREATE INDEX IF NOT EXISTS document_order_space ON document_order(space_id,position);

///|
/// Capture the current list once; edits must never become an ordering signal.
/// Existing positions remain authoritative, including retained trash entries.
fn Store::initialize_document_order(self : Store) -> Unit raise {
  self.db.execute(
    "INSERT INTO document_order(document_id,space_id,position) SELECT d.id,d.space_id,COALESCE(o.next_position,0)+ROW_NUMBER() OVER(PARTITION BY d.space_id ORDER BY d.updated_at DESC,d.id)-1 FROM documents d LEFT JOIN (SELECT space_id,MAX(position)+1 AS next_position FROM document_order GROUP BY space_id) o ON o.space_id=d.space_id WHERE NOT EXISTS(SELECT 1 FROM document_order existing WHERE existing.document_id=d.id)",
    [],
  )
  |> ignore
}

///|
/// Trashing retains the canonical document and its attachments for restoration.
/// Membership and the active-document gate also protect HTTP and live editing.
pub fn Store::trash_document(
  self : Store,
  user : User,
  id : String,
) -> Unit raise {
  guard self.document_space_including_trash(user, id) is Some(_) else {
    raise AccountError::Missing
  }
  self.db.execute(
    "INSERT INTO document_trash(document_id,deleted_by) VALUES (?,?) ON CONFLICT(document_id) DO NOTHING",
    [Text(id), Text(user.id)],
  )
  |> ignore
}

///|
fn Store::document_space_including_trash(
  self : Store,
  user : User,
  id : String,
) -> String? raise {
  self.db
  .query(
    "SELECT d.space_id FROM documents d JOIN space_members m ON m.space_id=d.space_id WHERE d.id=? AND m.user_id=?",
    [Text(id), Text(user.id)],
  )
  .get(0)
  .map(row => row.text(0))
}

///|
pub fn Store::restore_document(
  self : Store,
  user : User,
  id : String,
) -> Document raise {
  guard self.document_space_including_trash(user, id) is Some(_) else {
    raise AccountError::Missing
  }
  self.db.execute("DELETE FROM document_trash WHERE document_id=?", [Text(id)])
  |> ignore
  self.document_metadata(user, id).unwrap()
}

///|
pub fn Store::trashed_documents(
  self : Store,
  user : User,
  space : String,
) -> Array[Document] raise {
  guard self.space(user, space) is Some(_) else { raise AccountError::Missing }
  self.db
  .query(
    "SELECT d.*,u.display_name AS author,COALESCE(v.revision,1) AS title_revision FROM documents d JOIN users u ON u.id=d.author_id JOIN document_trash t ON t.document_id=d.id JOIN space_members m ON m.space_id=d.space_id LEFT JOIN document_title_versions v ON v.document_id=d.id WHERE d.space_id=? AND m.user_id=? ORDER BY t.deleted_at DESC,d.id",
    [Text(space), Text(user.id)],
  )
  .map(row_document)
}

///|
pub(all) enum DocumentOrderScope {
  SpaceOrder
  FolderOrder(String?)
}

///|
/// Folder reordering replaces only the active documents in that folder.
/// Older clients can still submit a space-wide order.
pub fn Store::reorder_documents(
  self : Store,
  user : User,
  space : String,
  order : Array[String],
  scope~ : DocumentOrderScope = SpaceOrder,
) -> Unit raise {
  if order.is_empty() || order.length() > 512 {
    raise AccountError::Invalid("documentOrder")
  }
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  guard self.space(user, space) is Some(_) else { raise AccountError::Missing }
  if scope is FolderOrder(folder) {
    self.require_folder_parent(space, folder)
  }
  let rows = self.db
    .query(
      "SELECT d.id,COALESCE(f.folder_id,''),t.document_id IS NULL FROM documents d LEFT JOIN document_order o ON o.document_id=d.id LEFT JOIN document_folders f ON f.document_id=d.id LEFT JOIN document_trash t ON t.document_id=d.id WHERE d.space_id=? ORDER BY o.position IS NULL,o.position,d.rowid DESC,d.id",
      [Text(space)],
    )
    .map(row => {
      let eligible = match scope {
        SpaceOrder => true
        FolderOrder(parent) => row.text(1) == parent.unwrap_or("")
      }
      (row.text(0), eligible && row.int(2) == 1)
    })
  let eligible : Set[String] = Set::from_array(
    rows.filter_map(row => if row.1 { Some(row.0) } else { None }),
  )
  let seen : Set[String] = Set::from_array(order)
  guard order.length() == seen.length() &&
    order.all(id => eligible.contains(id)) else {
    raise AccountError::Invalid("documentOrder")
  }
  let sorted = match scope {
    SpaceOrder =>
      [..order, ..rows.map(row => row.0).filter(id => !seen.contains(id))]
    FolderOrder(_) => {
      let siblings = [
        ..order,
        ..rows.filter_map(row => {
          if row.1 && !seen.contains(row.0) {
            Some(row.0)
          } else {
            None
          }
        }),
      ]
      let mut next = 0
      rows.map(row => {
        if row.1 {
          let id = siblings[next]
          next += 1
          id
        } else {
          row.0
        }
      })
    }
  }
  self.db.execute("DELETE FROM document_order WHERE space_id=?", [Text(space)])
  |> ignore
  for index, id in sorted {
    self.db.execute(
      "INSERT INTO document_order(document_id,space_id,position) VALUES (?,?,?)",
      [Text(id), Text(space), Int(index)],
    )
    |> ignore
  }
  self.db.commit()
  committed = true
}
