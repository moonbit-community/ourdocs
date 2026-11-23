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
      "SELECT id,name,parent_id FROM space_folders WHERE space_id=? ORDER BY name COLLATE NOCASE,id",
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
    "SELECT id,name,parent_id FROM space_folders WHERE space_id=? AND id=?",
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
  if !self.db
    .query(
      "SELECT 1 FROM space_folders WHERE space_id=? AND COALESCE(parent_id,'')=? AND name=? COLLATE NOCASE AND id<>?",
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
  { id, name, parent_id: parent, }
}

///|
pub(all) enum FolderChange {
  RenameFolder(String)
  MoveFolder(String?)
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
    MoveFolder(parent) => {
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
  if previous != folder {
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
