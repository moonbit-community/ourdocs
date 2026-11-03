///|
/// Wire encoding is base64; SQLite retains the original CRDT bytes as a BLOB.
pub(all) struct DocumentState {
  state : String
  schema_version : Int32
  revision : Int32
  updated_at : String
} derive(ToJson)

///|
pub(all) enum SaveResult {
  Saved(DocumentState)
  Conflict(DocumentState)
  Missing
  Invalid
  TooLarge
}

///|
fn state_from_row(row : @moondb.Row) -> DocumentState raise {
  {
    state: @base64.encode(row.blob_by("state")[:]),
    schema_version: row.int_by("schema_version"),
    revision: row.int_by("revision"),
    updated_at: row.text_by("updated_at"),
  }
}

///|
fn fresh_client() -> UInt64 {
  guard @env.rand(6) is Some(bytes) else {
    abort("secure randomness unavailable")
  }
  let mut value = 0UL
  for byte in bytes {
    value = value * 256UL + byte.to_uint64()
  }
  value + 1UL
}

///|
/// First access bootstraps once on the server, never independently per browser.
/// The unique key chooses one winner even when two connections initialize at once.
pub fn Store::document_state(
  self : Store,
  user : User,
  id : String,
) -> DocumentState? raise {
  guard self.document_metadata(user, id) is Some(document) else { return None }
  let rows = self.db.query(
    "SELECT * FROM document_states WHERE document_id = ?",
    [@moondb.Text(id)],
  )
  if !rows.is_empty() {
    return Some(state_from_row(rows[0]))
  }
  let blocks = self.legacy_blocks(id)
  let initial : @core.Document = if blocks.is_empty() {
    @core.Document::empty()
  } else {
    {
      blocks: blocks.map(block => {
        @core.Text(block.id, Paragraph, [{ text: block.content, marks: [], }])
      }),
    }
  }
  let session = match @collab.Session::new(client_id=fresh_client(), initial~) {
    Ok(session) => session
    Err(error) => fail("Legacy document conversion failed: \{error}")
  }
  defer session.destroy()
  self.db.execute(
    "INSERT INTO document_states(document_id, state, schema_version, revision, updated_at) VALUES (?, ?, 1, 1, ?) ON CONFLICT(document_id) DO NOTHING",
    [
      @moondb.Text(id),
      @moondb.Blob(session.export_update()),
      @moondb.Text(document.updated_at),
    ],
  )
  |> ignore
  Some(
    state_from_row(
      self.db.query("SELECT * FROM document_states WHERE document_id = ?", [
        @moondb.Text(id),
      ])[0],
    ),
  )
}

///|
/// Authorization, compare-and-swap, state and metadata commit together. Importing
/// into a disposable session validates bytes without mutating the durable state.
pub fn Store::save_document_state(
  self : Store,
  user : User,
  id : String,
  state : String,
  schema_version : Int32,
  revision : Int32,
) -> SaveResult raise {
  // Check membership before looking up or decoding private document state.
  guard self.document_metadata(user, id) is Some(_) else { return Missing }
  if state.length() > 2796204 {
    return TooLarge
  }
  if schema_version != 1 || revision < 1 {
    return Invalid
  }
  let bytes = @base64.decode(state) catch { _ => return Invalid }
  if bytes.length() > 2097152 {
    return TooLarge
  }
  let incoming = match @collab.Session::join(client_id=fresh_client(), bytes) {
    Ok(session) => session
    Err(_) => return Invalid
  }
  defer incoming.destroy()
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  let rows = self.db.query(
    "SELECT s.* FROM document_states s JOIN documents d ON d.id = s.document_id JOIN space_members m ON m.space_id = d.space_id WHERE s.document_id = ? AND m.user_id = ?",
    [@moondb.Text(id), @moondb.Text(user.id)],
  )
  if rows.is_empty() {
    return Missing
  }
  let current = state_from_row(rows[0])
  if current.revision != revision {
    return Conflict(current)
  }
  // Preserve all existing CRDT identities even if a client submits only a diff.
  let existing = rows[0].blob_by("state")
  if incoming.receive(existing) is Err(_) ||
    incoming.view().snapshot.document.validate() is Some(_) {
    return Invalid
  }
  let merged = incoming.export_update()
  if merged.length() > 2097152 {
    return TooLarge
  }
  let result = self.db.execute(
    "UPDATE document_states SET state = ?, revision = revision + 1, updated_at = strftime('%Y-%m-%dT%H:%M:%SZ', 'now') WHERE document_id = ? AND revision = ?",
    [@moondb.Blob(merged), @moondb.Text(id), @moondb.Int(revision)],
  )
  if result.rows_affected != 1L {
    return Conflict(current)
  }
  self.db.execute(
    "UPDATE documents SET updated_at = (SELECT updated_at FROM document_states WHERE document_id = ?) WHERE id = ?",
    [@moondb.Text(id), @moondb.Text(id)],
  )
  |> ignore
  let saved = state_from_row(
    self.db.query("SELECT * FROM document_states WHERE document_id = ?", [
      @moondb.Text(id),
    ])[0],
  )
  self.db.commit()
  committed = true
  Saved(saved)
}

///|
pub extend DocumentState with ToJson::{to_json}
