///|
/// Wire encoding is base64; SQLite retains the original CRDT bytes as a BLOB.
#derive(ToJson)
pub(all) struct DocumentState {
  state : String
  schema_version : Int32
  revision : Int32
  updated_at : String
}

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
  self.read_or_initialize_document_state(user, id, in_transaction=false)
}

///|
fn Store::read_or_initialize_document_state(
  self : Store,
  user : User,
  id : String,
  in_transaction~ : Bool,
) -> DocumentState? raise {
  guard self.document_metadata(user, id) is Some(document) else { return None }
  let rows = self.db.query(
    "SELECT * FROM document_states WHERE document_id = ?",
    [@moondb.Text(id)],
  )
  if !rows.is_empty() {
    return Some(state_from_row(rows[0]))
  }
  if !in_transaction {
    self.db.begin_write()
    errdefer (self.db.rollback() catch { _ => () })
    let state = self.read_or_initialize_document_state(
      user,
      id,
      in_transaction=true,
    )
    self.db.commit()
    return state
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
  let inserted = self.db.execute(
    "INSERT INTO document_states(document_id, state, schema_version, revision, updated_at) VALUES (?, ?, 1, 1, ?) ON CONFLICT(document_id) DO NOTHING",
    [
      @moondb.Text(id),
      @moondb.Blob(session.export_update()),
      @moondb.Text(document.updated_at),
    ],
  )
  if inserted.rows_affected == 1L {
    self.index_document_blocks(id, document_search_blocks(initial), 1)
  }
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
  if state.length() > 2796204 {
    return TooLarge
  }
  let bytes = @base64.decode(state) catch { _ => return Invalid }
  if (schema_version < 1 || schema_version > 16) || revision < 1 {
    return Invalid
  }
  self.commit_document_update(user, id, bytes, Some(revision), schema_version)
}

///|
/// Both HTTP snapshots and WebSocket deltas enter this durable authority.
pub fn Store::apply_document_update(
  self : Store,
  user : User,
  id : String,
  update : Bytes,
  supported_schema~ : Int32 = 16,
) -> SaveResult raise {
  self.commit_document_update(user, id, update, None, supported_schema)
}

///|
fn Store::commit_document_update(
  self : Store,
  user : User,
  id : String,
  bytes : Bytes,
  expected : Int32?,
  supported_schema : Int32,
  mcp_request~ : (String, String)? = None,
) -> SaveResult raise {
  if bytes.length() > @sync.max_document_bytes {
    return TooLarge
  }
  if mcp_request is Some(_) {
    self.db.begin_write()
  } else {
    self.db.begin()
  }
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  guard self.document_access(user, id) is Some({ can_edit: true, .. }) else {
    return Missing
  }
  let rows = self.db.query(
    "SELECT * FROM document_states WHERE document_id = ?",
    [@moondb.Text(id)],
  )
  if rows.is_empty() {
    return Missing
  }
  let current = state_from_row(rows[0])
  if mcp_request is Some((request, fingerprint)) {
    guard attachment_hex(request, 32) && attachment_hex(fingerprint, 64) else {
      return Invalid
    }
    match self.mcp_write_was_committed(user, id, request, fingerprint) {
      Some(true) => {
        self.db.commit()
        committed = true
        return Saved(current)
      }
      Some(false) => raise McpRequestConflict
      None => ()
    }
  }
  if supported_schema < current.schema_version {
    return Invalid
  }
  if expected is Some(revision) && current.revision != revision {
    return Conflict(current)
  }
  let existing = rows[0].blob_by("state")
  let incoming = match
    @collab.Session::join(client_id=fresh_client(), existing) {
    Ok(session) => session
    Err(_) => return Invalid
  }
  defer incoming.destroy()
  let previous_document = incoming.view().snapshot.document
  let previous_mentions = if current.schema_version >= 11 {
    mention_occurrences(previous_document)
  } else {
    Map([])
  }
  if incoming.receive(bytes) is Err(_) || incoming.has_pending_updates() {
    return Invalid
  }
  let document = incoming.view().snapshot.document
  if document.validate() is Some(_) {
    return Invalid
  }
  for leaf in document.leaves() {
    if leaf.kind is Attachment(attrs) {
      let rows = self.db.query(
        "SELECT 1 FROM document_attachments WHERE id = ? AND document_id = ? AND status = 'ready' AND content_type = 'application/octet-stream' AND filename = ? AND size = ?",
        [
          Text(attrs.attachment_id),
          Text(id),
          Text(attrs.filename),
          Int(attrs.size),
        ],
      )
      if rows.is_empty() {
        return Invalid
      }
    }
    if leaf.kind is Image(attrs) {
      let rows = self.db.query(
        "SELECT document_id, content_type FROM document_attachments WHERE id = ?",
        [@moondb.Text(attrs.attachment_id)],
      )
      // Clipboard placeholders can arrive before the writer reserves them.
      // Once an attachment exists, its stored document is authoritative.
      let belongs = match rows.get(0) {
        Some(row) => row.text(0) == id && row.text(1).has_prefix("image/")
        None => @core.is_clipboard_attachment_id(id, attrs.attachment_id)
      }
      if !belongs {
        return Invalid
      }
    }
  }
  let merged = incoming.export_update()
  if merged.length() > @sync.max_document_bytes {
    return TooLarge
  }
  // Duplicate/reconnect updates need acknowledgment, not another revision.
  if merged == existing {
    if mcp_request is Some((request, fingerprint)) {
      self.record_mcp_write(user, request, fingerprint, id)
    }
    self.db.commit()
    committed = true
    return Saved(current)
  }
  let schema_version = incoming.required_schema().max(current.schema_version)
  if supported_schema < schema_version {
    return Invalid
  }
  self.activate_document_schema(schema_version)
  let revision = current.revision
  let result = self.db.execute(
    "UPDATE document_states SET state = ?, schema_version = ?, revision = revision + 1, updated_at = strftime('%Y-%m-%dT%H:%M:%SZ', 'now') WHERE document_id = ? AND revision = ?",
    [
      @moondb.Blob(merged),
      @moondb.Int(schema_version),
      @moondb.Text(id),
      @moondb.Int(revision),
    ],
  )
  if result.rows_affected != 1L {
    return Conflict(current)
  }
  if mcp_request is Some((request, fingerprint)) {
    self.record_mcp_write(user, request, fingerprint, id)
  }
  self.db.execute(
    "UPDATE documents SET updated_at = (SELECT updated_at FROM document_states WHERE document_id = ?) WHERE id = ?",
    [@moondb.Text(id), @moondb.Text(id)],
  )
  |> ignore
  if document != previous_document {
    self.record_document_contribution(id, user)
    self.index_document_blocks(
      id,
      document_search_blocks(document),
      revision + 1,
    )
  } else {
    // A storage-only revision can reuse the same block contents and positions.
    // If the document has not been backfilled, index it on this save.
    let indexed = self.db.execute(
      "UPDATE document_search SET blocks_revision=? WHERE document_id=? AND blocks_revision=?",
      [Int(revision + 1), Text(id), Int(revision)],
    )
    if indexed.rows_affected == 0L {
      self.index_document_blocks(
        id,
        document_search_blocks(document),
        revision + 1,
      )
    }
  }
  if schema_version >= 11 {
    self.reconcile_mentions(
      user,
      id,
      previous_mentions,
      mention_occurrences(document),
    )
  }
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

///|
/// Apply feature storage changes in the caller's document or seed transaction.
fn Store::activate_document_schema(
  self : Store,
  schema_version : Int32,
) -> Unit raise {
  if self.db.is_postgres() {
    return
  }
  if schema_version >= 13 &&
    self.db.query("PRAGMA user_version", [])[0].int(0) < 14 {
    self.db.exec_script(code_languages_migration)
  }
  if schema_version >= 14 &&
    self.db.query("PRAGMA user_version", [])[0].int(0) < 15 {
    self.db.exec_script(math_schema_migration)
  }
  if schema_version >= 15 &&
    self.db.query("PRAGMA user_version", [])[0].int(0) < 16 {
    self.db.exec_script(math_block_schema_migration)
  }
  if schema_version >= 16 &&
    self.db.query("PRAGMA user_version", [])[0].int(0) < 17 {
    self.db.exec_script(attachment_block_migration)
  } else if schema_version == 12 &&
    self.db.query("PRAGMA user_version", [])[0].int(0) < 13 {
    self.db.exec_script(todo_due_migration)
  } else if schema_version == 11 &&
    self.db.query("PRAGMA user_version", [])[0].int(0) < 12 {
    self.db.exec_script(mention_migration)
  } else if schema_version == 10 &&
    self.db.query("PRAGMA user_version", [])[0].int(0) < 11 {
    self.db.exec_script(heading4_migration)
  } else if schema_version == 9 &&
    self.db.query("PRAGMA user_version", [])[0].int(0) < 10 {
    self.db.exec_script(todo_migration)
  } else if schema_version == 8 &&
    self.db.query("PRAGMA user_version", [])[0].int(0) < 9 {
    self.db.exec_script(table_migration)
  } else if schema_version == 7 &&
    self.db.query("PRAGMA user_version", [])[0].int(0) < 8 {
    self.db.exec_script(image_migration)
  } else if schema_version == 6 &&
    self.db.query("PRAGMA user_version", [])[0].int(0) < 7 {
    self.db.exec_script(divider_migration)
  } else if schema_version == 5 &&
    self.db.query("PRAGMA user_version", [])[0].int(0) < 6 {
    self.db.exec_script(code_migration)
  } else if schema_version == 4 &&
    self.db.query("PRAGMA user_version", [])[0].int(0) < 5 {
    self.db.exec_script(nested_list_migration)
  } else if schema_version == 3 &&
    self.db.query("PRAGMA user_version", [])[0].int(0) < 4 {
    self.db.exec_script(list_migration)
  } else if schema_version == 2 &&
    self.db.query("PRAGMA user_version", [])[0].int(0) < 3 {
    self.db.exec_script(order_migration)
  }
}
