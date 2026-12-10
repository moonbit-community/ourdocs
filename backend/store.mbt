///|
#warnings("-50")
extend @moonsqlite.SqliteDriver with @moondb.Driver::{
  query,
  execute,
  begin,
  commit,
  rollback,
  close,
  query_stream,
}

///|
pub struct Store {
  db : Database
}

///|
#derive(ToJson)
pub(all) struct User {
  id : String
  username : String
  display_name : String
  main_space_id : String
}

///|
#derive(ToJson)
pub(all) struct Space {
  id : String
  name : String
  description : String
}

///|
#derive(ToJson)
pub(all) struct Document {
  id : String
  space_id : String
  title : String
  summary : String
  author : String
  author_id : String
  updated_at : String
  title_revision : Int32
}

///|
#derive(ToJson)
pub(all) struct Block {
  id : String
  kind : String
  position : Int32
  content : String
}

///|
pub fn Store::open(path : String) -> Store raise {
  let db = SQLite(@moonsqlite.SqliteDriver::open(path))
  errdefer db.close()
  db.exec_script("PRAGMA foreign_keys = ON; PRAGMA busy_timeout = 5000;")
  let version = db.query("PRAGMA user_version", [])[0].int(0)
  if version > 15 {
    fail("Database schema is newer than this server supports.")
  }
  db.exec_script("PRAGMA journal_mode = WAL; PRAGMA synchronous = FULL;")
  let store = { db, }
  if version < 2 {
    db.begin_write()
    errdefer (db.rollback() catch { _ => () })
    if db
      .query(
        "SELECT 1 FROM sqlite_schema WHERE type='table' AND name='documents'",
        [],
      )
      .is_empty() {
      store.install_sqlite_schema()
      store.install_document_search()
      store.record_database_migration()
      db.exec_script("PRAGMA user_version = 2;")
    }
    db.commit()
  }
  store
}

///|
fn Store::install_sqlite_schema(self : Store) -> Unit raise {
  let db = self.db
  db.exec_script(schema)
  db.exec_script(attachment_schema)
  db.exec_script(accounts_schema)
  db.exec_script(mcp_token_schema)
  db.exec_script(account_username_schema)
  db.exec_script(account_emails_schema)
  db.exec_script(settings_schema)
  db.exec_script(document_management_schema)
  db.exec_script(folder_schema)
  db.exec_script(document_sharing_schema)
  db.exec_script(recent_documents_schema)
  db.exec_script(pinned_documents_schema)
  db.exec_script(document_comments_schema)
  db.exec_script(comment_import_schema)
  db.exec_script(document_import_schema)
  db.exec_script(notification_schema)
  db.exec_script(mention_email_schema)
  db.exec_script(comment_notifications_schema)
}

///|
pub fn Store::close(self : Store) -> Unit {
  self.db.close()
}

///|
pub fn Store::ready(self : Store) -> Bool {
  (self.db.query("SELECT 1", []).length() == 1) catch {
    _ => false
  }
}

///|
fn random_hex(length : Int32) -> String {
  guard @env.rand(length) is Some(bytes) else {
    abort("secure randomness unavailable")
  }
  @crypto.bytes_to_hex_string(bytes)
}

///|
fn token_hash(token : String) -> String {
  @crypto.bytes_to_hex_string(@crypto.sha256(@utf8.encode(token)))
}

///|
fn password_hash(password : String) -> String raise {
  guard @env.rand(@bcrypt.salt_length) is Some(salt) else {
    abort("secure randomness unavailable")
  }
  @bcrypt.hash(password=@utf8.encode(password), salt~, cost=12)
}

///|
fn row_user(row : @moondb.Row) -> User raise {
  {
    id: row.text_by("id"),
    username: row.text_by("username"),
    display_name: row.text_by("display_name"),
    main_space_id: row.text_by("main_space_id"),
  }
}

///|
fn row_document(row : @moondb.Row) -> Document raise {
  {
    id: row.text_by("id"),
    space_id: row.text_by("space_id"),
    title: row.text_by("title"),
    summary: row.text_by("summary"),
    author: row.text_by("author"),
    author_id: row.text_by("author_id"),
    updated_at: row.text_by("updated_at"),
    title_revision: row.int_by("title_revision"),
  }
}

///|
pub fn Store::login(
  self : Store,
  identity : String,
  password : String,
) -> (User, String)? raise {
  // bcrypt accepts at most 72 password bytes; reject instead of truncating.
  guard @utf8.encode(password).length() <= 72 else { return None }
  let identifier = identity.trim().to_owned()
  let rows = self.db.query(
    "SELECT * FROM users WHERE username=? OR id=(SELECT user_id FROM account_emails WHERE email=?)",
    [Text(identifier), Text(normalize_email(identifier))],
  )
  guard rows.length() == 1 else { return None }
  let row = rows[0]
  let valid = @bcrypt.verify(
    password=@utf8.encode(password),
    hashed=row.text_by("password_hash"),
  ) catch {
    _ => false
  }
  guard valid else { return None }
  let user = row_user(row)
  self.ensure_personal_space(user)
  let token = random_hex(32)
  self.db.execute("DELETE FROM sessions WHERE expires_at <= unixepoch()", [])
  |> ignore
  self.db.execute(
    "INSERT INTO sessions(token_hash, user_id, expires_at) VALUES (?, ?, unixepoch() + 604800)",
    [Text(token_hash(token)), Text(user.id)],
  )
  |> ignore
  Some((user, token))
}

///|
pub fn Store::current_user(self : Store, token : String) -> User? raise {
  guard token.length() == 64 else { return None }
  let rows = self.db.query(
    "SELECT u.* FROM users u JOIN sessions s ON s.user_id = u.id WHERE s.token_hash = ? AND s.expires_at > unixepoch()",
    [Text(token_hash(token))],
  )
  if rows.length() == 1 {
    Some(row_user(rows[0]))
  } else {
    None
  }
}

///|
pub fn Store::logout(self : Store, token : String) -> Unit raise {
  self.db.execute("DELETE FROM sessions WHERE token_hash = ?", [
    Text(token_hash(token)),
  ])
  |> ignore
}

///|
pub fn Store::space(
  self : Store,
  user : User,
  space_id : String,
) -> Space? raise {
  let rows = self.db.query(
    "SELECT s.* FROM spaces s JOIN space_members m ON m.space_id = s.id WHERE s.id = ? AND m.user_id = ?",
    [Text(space_id), Text(user.id)],
  )
  if rows.length() == 1 {
    let r = rows[0]
    Some({
      id: r.text_by("id"),
      name: r.text_by("name"),
      description: r.text_by("description"),
    })
  } else {
    None
  }
}

///|
pub fn Store::documents(
  self : Store,
  user : User,
  space_id : String,
) -> Array[Document] raise {
  let rows = self.db.query(
    "SELECT d.*, u.display_name AS author, COALESCE(v.revision, 1) AS title_revision FROM documents d JOIN users u ON u.id = d.author_id JOIN space_members m ON m.space_id = d.space_id LEFT JOIN document_title_versions v ON v.document_id = d.id LEFT JOIN document_order o ON o.document_id=d.id WHERE d.space_id = ? AND m.user_id = ? AND NOT EXISTS(SELECT 1 FROM document_trash t WHERE t.document_id=d.id) ORDER BY o.position IS NULL,o.position,d.rowid DESC,d.id ASC",
    [Text(space_id), Text(user.id)],
  )
  rows.map(row_document)
}

///|
pub fn Store::document_metadata(
  self : Store,
  user : User,
  id : String,
) -> Document? raise {
  guard self.document_access(user, id) is Some(_) else { return None }
  let rows = self.db.query(
    "SELECT d.*, u.display_name AS author, COALESCE(v.revision, 1) AS title_revision FROM documents d JOIN users u ON u.id = d.author_id LEFT JOIN document_title_versions v ON v.document_id = d.id WHERE d.id = ?",
    [Text(id)],
  )
  guard rows.length() == 1 else { return None }
  Some(row_document(rows[0]))
}

///|
pub fn Store::document(
  self : Store,
  user : User,
  id : String,
) -> (Document, Array[Block])? raise {
  guard self.document_metadata(user, id) is Some(document) else { return None }
  Some((document, self.legacy_blocks(id)))
}

///|
fn Store::legacy_blocks(self : Store, id : String) -> Array[Block] raise {
  self.db
  .query(
    "SELECT id, kind, position, content FROM blocks WHERE document_id = ? ORDER BY position ASC, id ASC",
    [Text(id)],
  )
  .map(r => {
    id: r.text_by("id"),
    kind: r.text_by("kind"),
    position: r.int_by("position"),
    content: r.text_by("content"),
  })
}

///|
pub extend User with ToJson::{to_json}

///|
pub extend Space with ToJson::{to_json}

///|
pub extend Document with ToJson::{to_json}

///|
pub extend Block with ToJson::{to_json}
