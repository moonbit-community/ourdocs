///|
let folder_schema : String =
  #|CREATE TABLE IF NOT EXISTS space_folders (
  #|  id TEXT PRIMARY KEY,
  #|  space_id TEXT NOT NULL REFERENCES spaces(id) ON DELETE CASCADE,
  #|  parent_id TEXT,
  #|  name TEXT NOT NULL,
  #|  UNIQUE(space_id,id),
  #|  FOREIGN KEY(space_id,parent_id) REFERENCES space_folders(space_id,id)
  #|);
  #|CREATE UNIQUE INDEX IF NOT EXISTS space_folder_names
  #|  ON space_folders(space_id,COALESCE(parent_id,''),name COLLATE NOCASE);
  #|CREATE INDEX IF NOT EXISTS space_folders_parent ON space_folders(space_id,parent_id);
  #|CREATE TABLE IF NOT EXISTS space_folder_order (
  #|  folder_id TEXT PRIMARY KEY REFERENCES space_folders(id) ON DELETE CASCADE,
  #|  position INTEGER NOT NULL
  #|);
  #|CREATE TABLE IF NOT EXISTS document_folders (
  #|  document_id TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
  #|  folder_id TEXT NOT NULL REFERENCES space_folders(id) ON DELETE CASCADE
  #|);
  #|CREATE INDEX IF NOT EXISTS document_folders_folder ON document_folders(folder_id);
  #|CREATE TABLE IF NOT EXISTS folder_create_requests (
  #|  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  #|  request_id TEXT NOT NULL,
  #|  folder_id TEXT REFERENCES space_folders(id) ON DELETE SET NULL,
  #|  PRIMARY KEY(user_id,request_id)
  #|);

///|
#derive(ToJson)
pub(all) struct Folder {
  id : String
  name : String
  parent_id : String?
  position : Int32?
}

///|
#derive(ToJson)
pub(all) struct FolderIndex {
  folders : Array[Folder]
  locations : Map[String, String]
}

///|
pub(all) suberror FolderError {
  DuplicateName
  NotEmpty
  Cycle
}

///|
fn folder_value(id : String?) -> @moondb.Value {
  match id {
    Some(id) => Text(id)
    None => Null
  }
}

///|
fn folder_row(row : @moondb.Row) -> Folder raise {
  {
    id: row.text(0),
    name: row.text(1),
    parent_id: if row.is_null(2) {
      None
    } else {
      Some(row.text(2))
    },
    position: if row.is_null(3) {
      None
    } else {
      Some(row.int(3))
    },
  }
}

///|
pub fn Store::folder_index(
  self : Store,
  user : User,
  space : String,
) -> FolderIndex raise {
  guard self.space(user, space) is Some(_) else { raise AccountError::Missing }
  let folders = self.db
    .query(
      "SELECT f.id,f.name,f.parent_id,o.position FROM space_folders f LEFT JOIN space_folder_order o ON o.folder_id=f.id WHERE f.space_id=? ORDER BY o.position IS NULL,o.position,lower(f.name),f.id",
      [Text(space)],
    )
    .map(folder_row)
  let locations : Map[String, String] = Map([])
  for
    row in self.db.query(
      "SELECT l.document_id,l.folder_id FROM document_folders l JOIN space_folders f ON f.id=l.folder_id JOIN documents d ON d.id=l.document_id AND d.space_id=f.space_id WHERE f.space_id=? AND NOT EXISTS(SELECT 1 FROM document_trash t WHERE t.document_id=l.document_id)",
      [Text(space)],
    ) {
    locations[row.text(0)] = row.text(1)
  }
  { folders, locations, }
}

///|
fn Store::space_folder(
  self : Store,
  space : String,
  id : String,
) -> Folder? raise {
  self.db
  .query(
    "SELECT f.id,f.name,f.parent_id,o.position FROM space_folders f LEFT JOIN space_folder_order o ON o.folder_id=f.id WHERE f.space_id=? AND f.id=?",
    [Text(space), Text(id)],
  )
  .get(0)
  .map(folder_row)
}

///|
fn Store::require_folder_parent(
  self : Store,
  space : String,
  parent : String?,
) -> Unit raise {
  if parent is Some(id) && self.space_folder(space, id) is None {
    raise AccountError::Missing
  }
}

///|
fn folder_name(name : String) -> String raise {
  let name = name.trim().to_owned()
  guard valid_title(name) else { raise AccountError::Invalid("folderName") }
  name
}

///|
fn Store::require_unique_folder_name(
  self : Store,
  space : String,
  parent : String?,
  name : String,
  except : String,
) -> Unit raise {
  let name_key = if self.db.is_postgres() {
    "lower(CAST(? AS TEXT) COLLATE \"C\")"
  } else {
    "lower(?)"
  }
  if !self.db
    .query(
      "SELECT 1 FROM space_folders WHERE space_id=? AND COALESCE(parent_id,'')=? AND lower(name)=" +
      name_key +
      " AND id<>?",
      [Text(space), Text(parent.unwrap_or("")), Text(name), Text(except)],
    )
    .is_empty() {
    raise FolderError::DuplicateName
  }
}

///|
pub fn Store::create_folder(
  self : Store,
  user : User,
  space : String,
  parent : String?,
  name : String,
  request_id : String,
) -> Folder raise {
  let name = folder_name(name)
  guard valid_account_code(request_id) else {
    raise AccountError::Invalid("folder")
  }
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  guard self.space(user, space) is Some(_) else { raise AccountError::Missing }
  if self.db.query(
      "SELECT COALESCE(folder_id,'') FROM folder_create_requests WHERE user_id=? AND request_id=?",
      [Text(user.id), Text(request_id)],
    )
    is [previous] {
    guard self.space_folder(space, previous.text(0)) is Some(folder) else {
      raise AccountError::Missing
    }
    self.db.commit()
    committed = true
    return folder
  }
  self.require_folder_parent(space, parent)
  self.require_unique_folder_name(space, parent, name, "")
  let id = "folder-" + random_hex(16)
  self.db.execute(
    "INSERT INTO space_folders(id,space_id,parent_id,name) VALUES(?,?,?,?)",
    [Text(id), Text(space), folder_value(parent), Text(name)],
  )
  |> ignore
  self.db.execute(
    "INSERT INTO folder_create_requests(user_id,request_id,folder_id) VALUES(?,?,?)",
    [Text(user.id), Text(request_id), Text(id)],
  )
  |> ignore
  self.db.commit()
  committed = true
  { id, name, parent_id: parent, position: None, }
}

///|
pub(all) enum FolderChange {
  RenameFolder(String)
  MoveFolder(String?)
  PlaceFolder(String?, String?)
}

///|
fn Store::position_folder(
  self : Store,
  space : String,
  id : String,
  parent : String?,
  before : String?,
) -> Int32 raise {
  let siblings = self.db
    .query(
      "SELECT f.id FROM space_folders f LEFT JOIN space_folder_order o ON o.folder_id=f.id WHERE f.space_id=? AND f.parent_id IS NOT DISTINCT FROM ? AND f.id<>? ORDER BY o.position IS NULL,o.position,lower(f.name),f.id",
      [Text(space), folder_value(parent), Text(id)],
    )
    .map(row => row.text(0))
  let position = if before is Some(anchor) {
    guard siblings.search(anchor) is Some(position) else {
      raise AccountError::Invalid("folderOrder")
    }
    position
  } else {
    siblings.length()
  }
  siblings.insert(position, id)
  for position, sibling in siblings {
    self.db.execute(
      "INSERT INTO space_folder_order(folder_id,position) VALUES(?,?) ON CONFLICT(folder_id) DO UPDATE SET position=excluded.position",
      [Text(sibling), @moondb.Int64(position.to_int64())],
    )
    |> ignore
  }
  position
}

///|
pub fn Store::update_folder(
  self : Store,
  user : User,
  space : String,
  id : String,
  change : FolderChange,
) -> Folder raise {
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  guard self.space(user, space) is Some(_) &&
    self.space_folder(space, id) is Some(folder) else {
    raise AccountError::Missing
  }
  let next = match change {
    RenameFolder(name) => { ..folder, name: folder_name(name), }
    MoveFolder(parent) | PlaceFolder(parent, _) => {
      self.require_folder_parent(space, parent)
      if parent is Some(parent) &&
        !self.db
        .query(
          "WITH RECURSIVE ancestors(id,parent_id) AS (SELECT id,parent_id FROM space_folders WHERE space_id=? AND id=? UNION SELECT f.id,f.parent_id FROM space_folders f JOIN ancestors a ON f.id=a.parent_id WHERE f.space_id=?) SELECT 1 FROM ancestors WHERE id=?",
          [Text(space), Text(parent), Text(space), Text(id)],
        )
        .is_empty() {
        raise FolderError::Cycle
      }
      { ..folder, parent_id: parent, }
    }
  }
  self.require_unique_folder_name(space, next.parent_id, next.name, id)
  self.db.execute(
    "UPDATE space_folders SET name=?,parent_id=? WHERE space_id=? AND id=?",
    [Text(next.name), folder_value(next.parent_id), Text(space), Text(id)],
  )
  |> ignore
  let next = if change is PlaceFolder(parent, before) {
    { ..next, position: Some(self.position_folder(space, id, parent, before)), }
  } else if next.parent_id != folder.parent_id {
    self.db.execute("DELETE FROM space_folder_order WHERE folder_id=?", [
      Text(id),
    ])
    |> ignore
    { ..next, position: None, }
  } else {
    next
  }
  self.db.commit()
  committed = true
  next
}

///|
pub fn Store::delete_folder(
  self : Store,
  user : User,
  space : String,
  id : String,
) -> Unit raise {
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  guard self.space(user, space) is Some(_) else { raise AccountError::Missing }
  // Discard only the folder. Documents already in Trash can still be restored.
  let removed = self.db.execute(
    "DELETE FROM space_folders WHERE space_id=? AND id=? AND NOT EXISTS(SELECT 1 FROM space_folders child WHERE child.space_id=? AND child.parent_id=?) AND NOT EXISTS(SELECT 1 FROM document_folders l WHERE l.folder_id=? AND NOT EXISTS(SELECT 1 FROM document_trash t WHERE t.document_id=l.document_id))",
    [Text(space), Text(id), Text(space), Text(id), Text(id)],
  )
  if removed.rows_affected == 0L && self.space_folder(space, id) is Some(_) {
    raise FolderError::NotEmpty
  }
  self.db.commit()
  committed = true
}

///|
fn Store::set_document_folder(
  self : Store,
  id : String,
  folder : String?,
) -> Unit raise {
  match folder {
    Some(folder) =>
      self.db.execute(
        "INSERT INTO document_folders(document_id,folder_id) VALUES(?,?) ON CONFLICT(document_id) DO UPDATE SET folder_id=excluded.folder_id",
        [Text(id), Text(folder)],
      )
      |> ignore
    None =>
      self.db.execute("DELETE FROM document_folders WHERE document_id=?", [
        Text(id),
      ])
      |> ignore
  }
}

///|
pub fn Store::document_folder(
  self : Store,
  user : User,
  id : String,
) -> String? raise {
  self.db
  .query(
    "SELECT l.folder_id FROM document_folders l JOIN documents d ON d.id=l.document_id JOIN space_members m ON m.space_id=d.space_id WHERE d.id=? AND m.user_id=?",
    [Text(id), Text(user.id)],
  )
  .get(0)
  .map(row => row.text(0))
}

///|
pub fn Store::move_document_to_folder(
  self : Store,
  user : User,
  id : String,
  folder : String?,
  before~ : String? = None,
) -> Unit raise {
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  guard self.document_access(user, id) is Some({ shared_only: false, .. }) &&
    self.document_space_including_trash(user, id) is Some(space) else {
    raise AccountError::Missing
  }
  self.require_folder_parent(space, folder)
  let previous = self.document_folder(user, id)
  if before is Some(anchor) {
    let position = self.db.query(
      "SELECT o.position FROM document_order o JOIN documents d ON d.id=o.document_id LEFT JOIN document_folders f ON f.document_id=d.id WHERE d.id=? AND d.id<>? AND d.space_id=? AND f.folder_id IS NOT DISTINCT FROM ? AND NOT EXISTS(SELECT 1 FROM document_trash t WHERE t.document_id=d.id)",
      [Text(anchor), Text(id), Text(space), folder_value(folder)],
    )
    guard position is [row] else {
      raise AccountError::Invalid("documentOrder")
    }
    let position = @moondb.Int64(row.int64(0))
    self.db.execute(
      "UPDATE document_order SET position=position+1 WHERE space_id=? AND position>=? AND document_id<>?",
      [Text(space), position, Text(id)],
    )
    |> ignore
    self.db.execute(
      "UPDATE document_order SET position=? WHERE document_id=?",
      [position, Text(id)],
    )
    |> ignore
  } else if previous != folder {
    self.db.execute(
      "UPDATE document_order SET position=(SELECT COALESCE(MAX(position)+1,0) FROM document_order WHERE space_id=?) WHERE document_id=?",
      [Text(space), Text(id)],
    )
    |> ignore
  }
  if previous != folder {
    self.set_document_folder(id, folder)
  }
  self.db.commit()
  committed = true
}
