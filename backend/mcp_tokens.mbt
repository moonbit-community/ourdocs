///|
let mcp_token_schema : String =
  #|CREATE TABLE IF NOT EXISTS mcp_tokens (
  #|  id TEXT PRIMARY KEY,
  #|  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE DEFERRABLE,
  #|  token_hash TEXT NOT NULL UNIQUE,
  #|  label TEXT NOT NULL,
  #|  scopes TEXT NOT NULL CHECK(scopes IN ('read', 'read write')),
  #|  created_at BIGINT NOT NULL DEFAULT (unixepoch()),
  #|  expires_at BIGINT NOT NULL,
  #|  revoked_at BIGINT
  #|);
  #|CREATE INDEX IF NOT EXISTS mcp_tokens_user ON mcp_tokens(user_id, created_at DESC);
  #|CREATE TABLE IF NOT EXISTS mcp_token_spaces (
  #|  token_id TEXT NOT NULL REFERENCES mcp_tokens(id) ON DELETE CASCADE DEFERRABLE,
  #|  space_id TEXT NOT NULL REFERENCES spaces(id) ON DELETE CASCADE DEFERRABLE,
  #|  PRIMARY KEY(token_id,space_id)
  #|);
  #|CREATE TABLE IF NOT EXISTS mcp_write_requests (
  #|  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE DEFERRABLE,
  #|  request_id TEXT NOT NULL,
  #|  document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE DEFERRABLE,
  #|  fingerprint TEXT NOT NULL,
  #|  PRIMARY KEY(user_id,request_id)
  #|);

///|
fn Store::record_mcp_write(
  self : Store,
  user : User,
  request_id : String,
  fingerprint : String,
  document_id : String,
) -> Unit raise {
  self.db.execute(
    "INSERT INTO mcp_write_requests(user_id,request_id,document_id,fingerprint) VALUES(?,?,?,?)",
    [
      @moondb.Text(user.id),
      @moondb.Text(request_id),
      @moondb.Text(document_id),
      @moondb.Text(fingerprint),
    ],
  )
  |> ignore
}

///|
#derive(ToJson)
pub(all) struct McpTokenInfo {
  id : String
  label : String
  scopes : String
  created_at : Int64
  expires_at : Int64
  space_ids : Array[String]
}

///|
#derive(ToJson)
pub(all) struct CreatedMcpToken {
  token : String
  info : McpTokenInfo
}

///|
#derive(ToJson)
pub(all) struct McpIdentity {
  user : User
  scopes : String
  space_ids : Array[String]
}

///|
fn row_mcp_token(row : @moondb.Row) -> McpTokenInfo raise {
  {
    id: row.text_by("id"),
    label: row.text_by("label"),
    scopes: row.text_by("scopes"),
    created_at: row.int64_by("created_at"),
    expires_at: row.int64_by("expires_at"),
    space_ids: [],
  }
}

///|
pub fn Store::create_mcp_token(
  self : Store,
  user : User,
  label : String,
  scopes : String,
  space_ids : Array[String],
) -> CreatedMcpToken raise {
  let label = label.trim().to_owned()
  guard !label.is_empty() && label.length() <= 80 else {
    raise AccountError::Invalid("mcpTokenLabel")
  }
  guard scopes == "read" || scopes == "read write" else {
    raise AccountError::Invalid("mcpTokenScopes")
  }
  self.db.begin_write()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  guard !space_ids.is_empty() &&
    space_ids.length() <= 64 &&
    Set::from_array(space_ids).length() == space_ids.length() &&
    space_ids.all(space => self.space(user, space) is Some(_)) else {
    raise AccountError::Invalid("mcpTokenSpaces")
  }
  let token = "odmcp_" + random_hex(32)
  let id = random_hex(16)
  self.db.execute(
    "INSERT INTO mcp_tokens(id,user_id,token_hash,label,scopes,expires_at) VALUES(?,?,?,?,?,unixepoch()+7776000)",
    [
      @moondb.Text(id),
      @moondb.Text(user.id),
      @moondb.Text(token_hash(token)),
      @moondb.Text(label),
      @moondb.Text(scopes),
    ],
  )
  |> ignore
  for space_id in space_ids {
    self.db.execute(
      "INSERT INTO mcp_token_spaces(token_id,space_id) VALUES(?,?)",
      [@moondb.Text(id), @moondb.Text(space_id)],
    )
    |> ignore
  }
  let info = self.db.query(
      "SELECT id,label,scopes,created_at,expires_at FROM mcp_tokens WHERE id=? AND user_id=?",
      [@moondb.Text(id), @moondb.Text(user.id)],
    )[0]
  self.db.commit()
  committed = true
  { token, info: { ..row_mcp_token(info), space_ids, }, }
}

///|
pub fn Store::mcp_tokens(
  self : Store,
  user : User,
) -> Array[McpTokenInfo] raise {
  self.db
  .query(
    "SELECT id,label,scopes,created_at,expires_at FROM mcp_tokens WHERE user_id=? AND revoked_at IS NULL AND expires_at>unixepoch() ORDER BY created_at DESC,id",
    [@moondb.Text(user.id)],
  )
  .map(row => {
    let id = row.text_by("id")
    {
      ..row_mcp_token(row),
      space_ids: self.db
      .query(
        "SELECT s.id FROM mcp_token_spaces ts JOIN spaces s ON s.id=ts.space_id JOIN space_members m ON m.space_id=s.id AND m.user_id=? WHERE ts.token_id=? ORDER BY s.id",
        [@moondb.Text(user.id), @moondb.Text(id)],
      )
      .map(space => space.text_by("id")),
    }
  })
}

///|
pub fn Store::revoke_mcp_token(
  self : Store,
  user : User,
  id : String,
) -> Bool raise {
  self.db.execute(
    "UPDATE mcp_tokens SET revoked_at=unixepoch() WHERE id=? AND user_id=? AND revoked_at IS NULL",
    [@moondb.Text(id), @moondb.Text(user.id)],
  ).rows_affected ==
  1L
}

///|
fn Store::mcp_write_was_committed(
  self : Store,
  user : User,
  id : String,
  request_id : String,
  fingerprint : String,
) -> Bool? raise {
  let rows = self.db.query(
    "SELECT document_id,fingerprint FROM mcp_write_requests WHERE user_id=? AND request_id=?",
    [@moondb.Text(user.id), @moondb.Text(request_id)],
  )
  match rows {
    [] => None
    [row] =>
      Some(
        row.text_by("document_id") == id &&
        row.text_by("fingerprint") == fingerprint,
      )
    _ => None
  }
}

///|
pub(all) suberror McpWriteError {
  McpRequestConflict
}

///|
pub fn Store::mcp_identity(self : Store, token : String) -> McpIdentity? raise {
  guard token.has_prefix("odmcp_") && token.length() == 70 else { return None }
  let rows = self.db.query(
    "SELECT u.*,m.scopes,m.id AS mcp_token_id FROM mcp_tokens m JOIN users u ON u.id=m.user_id WHERE m.token_hash=? AND m.revoked_at IS NULL AND m.expires_at>unixepoch()",
    [@moondb.Text(token_hash(token))],
  )
  guard rows is [row] else { return None }
  let user = row_user(row)
  let space_ids = self.db
    .query(
      "SELECT s.id FROM mcp_token_spaces ts JOIN spaces s ON s.id=ts.space_id JOIN space_members m ON m.space_id=s.id AND m.user_id=? WHERE ts.token_id=? ORDER BY s.id",
      [@moondb.Text(user.id), @moondb.Text(row.text_by("mcp_token_id"))],
    )
    .map(space => space.text_by("id"))
  Some({ user, scopes: row.text_by("scopes"), space_ids, })
}

///|
pub fn Store::mcp_identity_by_user(self : Store, id : String) -> User? raise {
  let rows = self.db.query("SELECT * FROM users WHERE id=?", [@moondb.Text(id)])
  if rows is [row] {
    Some(row_user(row))
  } else {
    None
  }
}

///|
pub fn McpIdentity::can_read(self : McpIdentity) -> Bool {
  self.scopes == "read" || self.scopes == "read write"
}

///|
pub fn McpIdentity::can_write(self : McpIdentity) -> Bool {
  self.scopes == "read write"
}

///|
pub fn McpIdentity::allows_space(self : McpIdentity, space_id : String) -> Bool {
  self.space_ids.contains(space_id)
}

///|
pub fn Store::document_for_mcp(
  self : Store,
  identity : McpIdentity,
  id : String,
) -> Document? raise {
  guard self.document_metadata(identity.user, id) is Some(document) &&
    identity.allows_space(document.space_id) else {
    return None
  }
  Some(document)
}
