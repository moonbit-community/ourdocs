///|
let comment_import_schema : String =
  #|CREATE TABLE IF NOT EXISTS comment_import_authors (
  #|  id INTEGER PRIMARY KEY,
  #|  space_id TEXT NOT NULL REFERENCES spaces(id) ON DELETE CASCADE,
  #|  source TEXT NOT NULL,
  #|  external_id TEXT NOT NULL,
  #|  display_name TEXT NOT NULL,
  #|  user_id TEXT REFERENCES users(id) ON DELETE SET NULL,
  #|  UNIQUE(space_id, source, external_id)
  #|);
  #|CREATE TABLE IF NOT EXISTS comment_import_threads (
  #|  thread_id TEXT PRIMARY KEY REFERENCES document_comment_threads(id) ON DELETE CASCADE,
  #|  space_id TEXT NOT NULL REFERENCES spaces(id) ON DELETE CASCADE,
  #|  source TEXT NOT NULL,
  #|  external_document_id TEXT NOT NULL,
  #|  external_id TEXT NOT NULL,
  #|  url TEXT NOT NULL,
  #|  UNIQUE(space_id, source, external_document_id, external_id)
  #|);
  #|CREATE TABLE IF NOT EXISTS comment_import_messages (
  #|  message_id TEXT PRIMARY KEY REFERENCES document_comment_messages(id) ON DELETE CASCADE,
  #|  thread_id TEXT NOT NULL REFERENCES comment_import_threads(thread_id) ON DELETE CASCADE,
  #|  external_id TEXT NOT NULL,
  #|  author_id INTEGER NOT NULL REFERENCES comment_import_authors(id) ON DELETE CASCADE,
  #|  UNIQUE(thread_id, external_id)
  #|);
  #|CREATE INDEX IF NOT EXISTS comment_import_messages_by_author
  #|  ON comment_import_messages(author_id);

///|
#derive(FromJson)
pub(all) struct CommentImportArchive {
  source : String
  authors : Map[String, String]
  documents : Array[CommentImportDocument]
}

///|
#derive(FromJson)
pub(all) struct CommentImportDocument {
  id : String
  title : String
  url : String
  threads : Array[CommentImportThread]
}

///|
#derive(FromJson)
pub(all) struct CommentImportThread {
  id : String
  quote : String
  selection : Bool
  source_deleted : Bool
  source_block : String?
  resolved : Bool
  messages : Array[CommentImportMessage]
}

///|
#derive(FromJson)
pub(all) struct CommentImportMessage {
  id : String
  author : String
  text : String
  created_at : Int64
}

///|
#derive(FromJson)
pub(all) struct CommentImportDestination {
  space_id : String
  owner_id : String
  documents : Map[String, String]
}

///|
#derive(FromJson)
pub(all) struct CommentImportAccounts {
  space_id : String
  owner_id : String
  source : String
  accounts : Map[String, String]
}

///|
#derive(ToJson)
pub(all) struct CommentImportReport {
  documents : Int32
  authors : Int32
  mut threads : Int32
  mut messages : Int32
  mut existing_threads : Int32
  mut existing_messages : Int32
  mut anchored : Int32
  mut unanchored : Int32
  mut resolved : Int32
}

///|
pub fn Store::migration_space_owner(
  self : Store,
  space : String,
  owner : String,
) -> User raise {
  guard self.db.query(
      "SELECT u.* FROM users u JOIN space_owners s ON s.user_id = u.id WHERE s.space_id = ? AND u.id = ?",
      [Text(space), Text(owner)],
    )
    is [row] else {
    raise AccountError::Forbidden
  }
  row_user(row)
}

///|
fn valid_comment_import_id(value : String) -> Bool {
  !value.is_empty() &&
  value.length() <= 240 &&
  value
  .iter()
  .all(char => {
    char.is_ascii_alphabetic() ||
    char.is_ascii_digit() ||
    ":-_.".contains_char(char)
  })
}

///|
fn Store::comment_import_author(
  self : Store,
  space : String,
  source : String,
  external : String,
  name : String,
) -> Int64 raise {
  guard valid_comment_import_id(external) &&
    !name.trim().is_empty() &&
    name.length() <= 240 &&
    !name.contains_char('\u0000') else {
    raise AccountError::Invalid("commentImportAuthor")
  }
  let key = [@moondb.Text(space), Text(source), Text(external)]
  self.db.execute(
    "INSERT INTO comment_import_authors(space_id,source,external_id,display_name) VALUES(?,?,?,?) ON CONFLICT(space_id,source,external_id) DO NOTHING",
    [..key, Text(name)],
  )
  |> ignore
  self.db.query(
    "SELECT id FROM comment_import_authors WHERE space_id = ? AND source = ? AND external_id = ?",
    key,
  )[0].int64(0)
}

///|
fn Store::import_comment_thread(
  self : Store,
  space : String,
  source : String,
  document : String,
  input : CommentImportDocument,
  thread : CommentImportThread,
  anchor : (String) -> CommentTarget?,
  revision : Int32,
  authors : Map[String, Int64],
  stats : CommentImportReport,
) -> Unit raise {
  guard valid_comment_import_id(thread.id) &&
    thread.quote.length() <= 4000 &&
    !thread.quote.contains_char('\u0000') &&
    thread.messages is [first, ..] else {
    raise AccountError::Invalid("commentImportThread")
  }
  let url = match thread.source_block {
    Some(block) if !thread.source_deleted && valid_comment_import_id(block) =>
      input.url + "#" + block
    _ => input.url
  }
  let receipt = self.db.query(
    "SELECT t.id,t.document_id,m.external_id FROM comment_import_threads i JOIN document_comment_threads t ON t.id = i.thread_id JOIN comment_import_messages m ON m.message_id = t.id WHERE i.space_id = ? AND i.source = ? AND i.external_document_id = ? AND i.external_id = ?",
    [Text(space), Text(source), Text(input.id), Text(thread.id)],
  )
  let thread_id = match receipt {
    [row] => {
      guard row.text(1) == document && row.text(2) == first.id else {
        raise AccountError::Conflict
      }
      stats.existing_threads += 1
      row.text(0)
    }
    _ => {
      let id = random_hex(16)
      let target = if thread.selection && !thread.source_deleted {
        anchor(thread.quote)
      } else {
        None
      }
      if target is Some(_) {
        stats.anchored += 1
      } else if thread.selection {
        stats.unanchored += 1
      }
      if thread.resolved {
        stats.resolved += 1
      }
      self.db.execute(
        "INSERT INTO document_comment_threads(id,document_id,anchor,focus,quote,document_revision,resolved) VALUES(?,?,?,?,?,?,?)",
        [
          Text(id),
          Text(document),
          Text(target.map(value => value.anchor).unwrap_or("")),
          Text(target.map(value => value.focus).unwrap_or("")),
          Text(thread.quote),
          Int(if target is Some(_) { revision } else { 0 }),
          Int(if thread.resolved { 1 } else { 0 }),
        ],
      )
      |> ignore
      self.db.execute(
        "INSERT INTO comment_import_threads(thread_id,space_id,source,external_document_id,external_id,url) VALUES(?,?,?,?,?,?)",
        [
          Text(id),
          Text(space),
          Text(source),
          Text(input.id),
          Text(thread.id),
          Text(url),
        ],
      )
      |> ignore
      stats.threads += 1
      id
    }
  }
  let seen : Set[String] = Set([])
  for index, message in thread.messages {
    guard valid_comment_import_id(message.id) &&
      !seen.contains(message.id) &&
      authors.get(message.author) is Some(author) &&
      !message.text.trim().is_empty() &&
      message.text.length() <= 16384 &&
      !message.text.contains_char('\u0000') &&
      message.created_at > 0L &&
      message.created_at <= 253402300799L else {
      raise AccountError::Invalid("commentImportMessage")
    }
    seen.insert(message.id)
    if self.db.query(
        "SELECT 1 FROM comment_import_messages WHERE thread_id = ? AND external_id = ?",
        [Text(thread_id), Text(message.id)],
      )
      is [_] {
      stats.existing_messages += 1
      continue
    }
    let id = if index == 0 { thread_id } else { random_hex(16) }
    self.db.execute(
      "INSERT INTO document_comment_messages(id,thread_id,request_id,body,created_at) VALUES(?,?,?,?,strftime('%Y-%m-%dT%H:%M:%SZ',?,'unixepoch'))",
      [
        Text(id),
        Text(thread_id),
        Text(message.id),
        Text(message.text),
        Int64(message.created_at),
      ],
    )
    |> ignore
    self.db.execute(
      "INSERT INTO comment_import_messages(message_id,thread_id,external_id,author_id) VALUES(?,?,?,?)",
      [Text(id), Text(thread_id), Text(message.id), Int64(author)],
    )
    |> ignore
    stats.messages += 1
  }
}

///|
pub fn Store::import_comments(
  self : Store,
  archive : CommentImportArchive,
  destination : CommentImportDestination,
  apply~ : Bool = false,
) -> CommentImportReport raise {
  guard valid_comment_import_id(archive.source) &&
    archive.documents.length() == destination.documents.length() else {
    raise AccountError::Invalid("commentImportDestination")
  }
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  let space = destination.space_id
  let actor = self.migration_space_owner(space, destination.owner_id)
  let authors : Map[String, Int64] = Map([])
  for external, name in archive.authors {
    authors[external] = self.comment_import_author(
      space,
      archive.source,
      external,
      name,
    )
  }
  let stats : CommentImportReport = {
    documents: archive.documents.length(),
    authors: authors.length(),
    threads: 0,
    messages: 0,
    existing_threads: 0,
    existing_messages: 0,
    anchored: 0,
    unanchored: 0,
    resolved: 0,
  }
  let seen : Set[String] = Set([])
  for input in archive.documents {
    guard valid_comment_import_id(input.id) &&
      destination.documents.get(input.id) is Some(document) &&
      !seen.contains(document) &&
      valid_comment_import_url(input.url, input.id) else {
      raise AccountError::Invalid("commentImportDocument")
    }
    seen.insert(document)
    guard self.document_metadata(actor, document) is Some(metadata) &&
      metadata.space_id == space &&
      self.document_access(actor, document) is Some({ can_edit: true, .. }) else {
      raise AccountError::Forbidden
    }
    guard metadata.title == input.title else {
      raise AccountError::Invalid("commentImportTitle")
    }
    self.import_comment_document(
      space,
      archive.source,
      document,
      input,
      authors,
      stats,
    )
  }
  if apply {
    self.db.commit()
    committed = true
  }
  stats
}

///|
fn valid_comment_import_url(url : String, document : String) -> Bool {
  guard url.length() <= 512 &&
    url.strip_prefix("https://") is Some(rest) &&
    rest.strip_suffix("/wiki/" + document) is Some(host) else {
    return false
  }
  (
    host == "feishu.cn" ||
    host.has_suffix(".feishu.cn") ||
    host == "larksuite.com" ||
    host.has_suffix(".larksuite.com")
  ) &&
  host
  .split(".")
  .all(label => {
    !label.is_empty() &&
    label
    .iter()
    .all(char => {
      char.is_ascii_alphabetic() || char.is_ascii_digit() || char == '-'
    })
  })
}

///|
priv struct CommentQuoteText {
  text : String
  units : Array[(Int32, Int32)]
}

///|
fn comment_import_quote_text(input : String) -> CommentQuoteText {
  let text = StringBuilder()
  let units : Array[(Int32, Int32)] = []
  let mut offset = 0
  let mut whitespace : (Int32, Int32)? = None
  for char in input {
    let start = offset
    offset += if char.is_bmp() { 1 } else { 2 }
    let code = char.to_int()
    // Feishu inserts zero-width formatting around runs and Markdown changes spacing.
    if (code >= 0x200b && code <= 0x200f) ||
      (code >= 0x202a && code <= 0x202e) ||
      (code >= 0x2060 && code <= 0x206f) ||
      code == 0xfeff {
      continue
    }
    if char.is_whitespace() {
      if !units.is_empty() {
        whitespace = Some(
          (whitespace.map(range => range.0).unwrap_or(start), offset),
        )
      }
      continue
    }
    if whitespace is Some(range) {
      text.write_char(' ')
      units.push(range)
      whitespace = None
    }
    let display = if code >= 0xff01 && code <= 0xff5e {
      (code - 0xfee0).unsafe_to_char()
    } else {
      char
    }
    text.write_char(display)
    for _ in start..<offset {
      units.push((start, offset))
    }
  }
  { text: text.to_string(), units, }
}

///|
fn comment_import_anchor(
  session : @collab.Session,
) -> (String) -> CommentTarget? {
  let leaves = session.view().snapshot.document
    .leaves()
    .filter_map(leaf => {
      if leaf.kind.is_atomic() {
        None
      } else {
        Some((leaf.start, comment_import_quote_text(leaf.text)))
      }
    })
  let resolve = session.text_range_resolver()
  quote => {
    let needle = comment_import_quote_text(quote).text
    guard !needle.is_empty() else { return None }
    let mut found = None
    for leaf in leaves {
      let (origin, normalized) = leaf
      if normalized.text.find(needle[:]) is Some(index) {
        guard found is None &&
          normalized.text[index + 1:].find(needle[:]) is None else {
          return None
        }
        found = Some(
          (
            origin + normalized.units[index].0,
            origin + normalized.units[index + needle.length() - 1].1,
          ),
        )
      }
    }
    guard found is Some((start, end)) else { return None }
    let (anchor, focus) = session.selection_range_anchors(start~, end~)
    guard resolve(anchor, focus) is Some(range) &&
      range.start == start &&
      range.end == end &&
      comment_import_quote_text(range.text).text == needle else {
      return None
    }
    Some({ anchor: @base64.encode(anchor[:]), focus: @base64.encode(focus[:]), })
  }
}

///|
fn Store::import_comment_document(
  self : Store,
  space : String,
  source : String,
  document : String,
  input : CommentImportDocument,
  authors : Map[String, Int64],
  stats : CommentImportReport,
) -> Unit raise {
  if input.threads.is_empty() {
    return
  }
  guard self.db.query(
      "SELECT state, revision FROM document_states WHERE document_id = ?",
      [Text(document)],
    )
    is [row] else {
    raise AccountError::Missing
  }
  let session = match
    @collab.Session::join(client_id=fresh_client(), row.blob_by("state")) {
    Ok(session) => session
    Err(_) => fail("Cannot load the document for comment import")
  }
  defer session.destroy()
  let anchor = comment_import_anchor(session)
  let revision = row.int_by("revision")
  let seen : Set[String] = Set([])
  for thread in input.threads {
    guard !seen.contains(thread.id) else { raise AccountError::Conflict }
    seen.insert(thread.id)
    self.import_comment_thread(
      space, source, document, input, thread, anchor, revision, authors, stats,
    )
  }
}

///|
/// Link an exported identity to an account reviewed by the space owner.
pub fn Store::link_comment_import_accounts(
  self : Store,
  input : CommentImportAccounts,
  apply~ : Bool = false,
  unlink~ : Bool = false,
) -> Int32 raise {
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  let space = input.space_id
  self.migration_space_owner(space, input.owner_id) |> ignore
  let mut changed = 0
  for external, user in input.accounts {
    guard self.db.query(
        "SELECT id, COALESCE(user_id,'') FROM comment_import_authors WHERE space_id = ? AND source = ? AND external_id = ?",
        [Text(space), Text(input.source), Text(external)],
      )
      is [author] else {
      raise AccountError::Missing
    }
    let current = author.text(1)
    if unlink {
      guard current.is_empty() || current == user else {
        raise AccountError::Conflict
      }
      if !current.is_empty() {
        self.db.execute(
          "UPDATE comment_import_authors SET user_id = NULL WHERE id = ?",
          [Int64(author.int64(0))],
        )
        |> ignore
        changed += 1
      }
    } else {
      guard self.db.query(
          "SELECT 1 FROM space_members WHERE space_id = ? AND user_id = ?",
          [Text(space), Text(user)],
        )
        is [_] else {
        raise AccountError::Forbidden
      }
      guard current.is_empty() || current == user else {
        raise AccountError::Conflict
      }
      if current.is_empty() {
        self.db.execute(
          "UPDATE comment_import_authors SET user_id = ? WHERE id = ?",
          [Text(user), Int64(author.int64(0))],
        )
        |> ignore
        changed += 1
      }
    }
  }
  if apply {
    self.db.commit()
    committed = true
  }
  changed
}
