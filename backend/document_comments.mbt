///|
let document_comments_schema : String =
  #|CREATE TABLE IF NOT EXISTS document_comment_threads (
  #|  id TEXT PRIMARY KEY,
  #|  document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  #|  anchor TEXT NOT NULL DEFAULT '',
  #|  focus TEXT NOT NULL DEFAULT '',
  #|  quote TEXT NOT NULL DEFAULT '',
  #|  document_revision INTEGER NOT NULL DEFAULT 0,
  #|  resolved INTEGER NOT NULL DEFAULT 0 CHECK(resolved IN (0, 1))
  #|);
  #|CREATE INDEX IF NOT EXISTS comment_threads_by_document
  #|  ON document_comment_threads(document_id, resolved);
  #|CREATE TABLE IF NOT EXISTS document_comment_messages (
  #|  id TEXT PRIMARY KEY,
  #|  thread_id TEXT NOT NULL REFERENCES document_comment_threads(id) ON DELETE CASCADE,
  #|  author_id TEXT REFERENCES users(id) ON DELETE SET NULL,
  #|  request_id TEXT NOT NULL,
  #|  body TEXT NOT NULL,
  #|  created_at TEXT NOT NULL DEFAULT(strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
  #|  UNIQUE(author_id, request_id)
  #|);
  #|CREATE INDEX IF NOT EXISTS comment_messages_by_thread
  #|  ON document_comment_messages(thread_id);

///|
let comment_notifications_schema : String =
  #|CREATE TABLE IF NOT EXISTS document_comment_notifications (
  #|  id INTEGER PRIMARY KEY AUTOINCREMENT,
  #|  message_id TEXT NOT NULL REFERENCES document_comment_messages(id) ON DELETE CASCADE,
  #|  recipient_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  #|  kind TEXT NOT NULL CHECK(kind IN ('comment', 'reply', 'mention')),
  #|  created_at TEXT NOT NULL DEFAULT(strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
  #|  read_at TEXT,
  #|  UNIQUE(message_id, recipient_id)
  #|);
  #|CREATE INDEX IF NOT EXISTS comment_notifications_by_recipient
  #|  ON document_comment_notifications(recipient_id, id DESC);

///|
#derive(ToJson)
pub(all) struct CommentTarget {
  anchor : String
  focus : String
}

///|
#derive(ToJson)
pub(all) struct CommentAnchor {
  id : String
  target : CommentTarget
  document_revision : Int32
}

///|
#derive(ToJson)
pub(all) struct DocumentCommentSummary {
  anchors : Array[CommentAnchor]
  unresolved_count : Int32
  resolved_count : Int32
  activity : Map[String, CommentThreadActivity]
}

///|
#derive(ToJson)
pub(all) struct CommentThreadActivity {
  resolved : Bool
  reply_count : Int32
}

///|
#derive(ToJson)
pub(all) struct CommentMessage {
  id : String
  author : String
  author_id : String?
  text : String
  created_at : String
}

///|
#derive(ToJson)
pub(all) struct CommentThread {
  id : String
  target : CommentTarget?
  quote : String
  source_url : String?
  document_revision : Int32
  resolved : Bool
  root : CommentMessage
  reply_count : Int32
}

///|
#derive(ToJson)
pub(all) struct CommentPage {
  threads : Array[CommentThread]
  next : String?
}

///|
#derive(ToJson)
pub(all) struct CommentDetail {
  thread : CommentThread
  replies : Array[CommentMessage]
  next : String?
  saved_reply_request : String?
}

///|
let comment_author_sql : String =
  #|LEFT JOIN users u ON u.id = m.author_id
  #|LEFT JOIN comment_import_messages imported_message ON imported_message.message_id = m.id
  #|LEFT JOIN comment_import_authors imported_author ON imported_author.id = imported_message.author_id
  #|LEFT JOIN users linked_author ON linked_author.id = imported_author.user_id

///|
let comment_author_display : String = "COALESCE(u.display_name, linked_author.display_name, imported_author.display_name, '')"

///|
let comment_author_id : String = "COALESCE(u.id, linked_author.id, '')"

///|
let comment_threads_sql : String = "SELECT t.rowid, t.id, t.anchor, t.focus, t.quote, t.document_revision, t.resolved, " +
  comment_author_display +
  ", m.body, m.created_at, (SELECT count(*) - 1 FROM document_comment_messages r WHERE r.thread_id = t.id), COALESCE(imported_thread.url, ''), " +
  comment_author_id +
  " " +
  "FROM document_comment_threads t JOIN document_comment_messages m ON m.id = t.id AND m.thread_id = t.id " +
  "LEFT JOIN comment_import_threads imported_thread ON imported_thread.thread_id = t.id " +
  comment_author_sql +
  " WHERE t.document_id = ?"

///|
pub fn Store::document_comment_anchors(
  self : Store,
  user : User,
  document : String,
) -> Array[CommentAnchor] raise {
  guard self.document_access(user, document) is Some(_) else {
    raise AccountError::Missing
  }
  self.unresolved_comment_anchors(document)
}

///|
pub fn Store::document_comment_summary(
  self : Store,
  user : User,
  document : String,
) -> DocumentCommentSummary raise {
  guard self.document_access(user, document) is Some(_) else {
    raise AccountError::Missing
  }
  let activity : Map[String, CommentThreadActivity] = Map([])
  let mut resolved_count = 0
  for
    row in self.db.query(
      "SELECT t.id, t.resolved, (SELECT count(*) - 1 FROM document_comment_messages m WHERE m.thread_id = t.id) FROM document_comment_threads t WHERE t.document_id = ?",
      [Text(document)],
    ) {
    let resolved = row.int(1) == 1
    if resolved {
      resolved_count += 1
    }
    activity[row.text(0)] = { resolved, reply_count: row.int(2), }
  }
  {
    anchors: self.unresolved_comment_anchors(document),
    unresolved_count: activity.length() - resolved_count,
    resolved_count,
    activity,
  }
}

///|
fn Store::unresolved_comment_anchors(
  self : Store,
  document : String,
) -> Array[CommentAnchor] raise {
  self.db
  .query(
    "SELECT id, anchor, focus, document_revision FROM document_comment_threads WHERE document_id = ? AND resolved = 0 AND anchor <> '' ORDER BY rowid DESC",
    [Text(document)],
  )
  .map(row => {
    id: row.text(0),
    target: { anchor: row.text(1), focus: row.text(2), },
    document_revision: row.int(3),
  })
}

///|
fn comment_thread(row : @moondb.Row) -> CommentThread raise {
  let id = row.text(1)
  let anchor = row.text(2)
  let source_url = row.text(11)
  let author_id = row.text(12)
  {
    id,
    target: if anchor.is_empty() {
      None
    } else {
      Some({ anchor, focus: row.text(3), })
    },
    quote: row.text(4),
    source_url: if source_url.is_empty() {
      None
    } else {
      Some(source_url)
    },
    document_revision: row.int(5),
    resolved: row.int(6) == 1,
    root: {
      id,
      author: row.text(7),
      author_id: if author_id.is_empty() {
        None
      } else {
        Some(author_id)
      },
      text: row.text(8),
      created_at: row.text(9),
    },
    reply_count: row.int(10),
  }
}

///|
pub fn Store::document_comments(
  self : Store,
  user : User,
  document : String,
  resolved : Bool,
  before : Int64,
) -> CommentPage raise {
  guard self.document_access(user, document) is Some(_) else {
    raise AccountError::Missing
  }
  let rows = self.db.query(
    comment_threads_sql +
    " AND t.resolved = ? AND (CAST(? AS BIGINT) = 0 OR t.rowid < ?) ORDER BY t.rowid DESC LIMIT 21",
    [
      Text(document),
      Int(if resolved { 1 } else { 0 }),
      Int64(before),
      Int64(before),
    ],
  )
  let count = rows.length().min(20)
  {
    threads: rows[:count].map(comment_thread),
    next: if rows.length() > count {
      Some(rows[count - 1].int64(0).to_string())
    } else {
      None
    },
  }
}

///|
pub fn Store::document_comment(
  self : Store,
  user : User,
  document : String,
  id : String,
  before : Int64,
  reply_request~ : String? = None,
) -> CommentDetail raise {
  guard self.document_access(user, document) is Some(_) else {
    raise AccountError::Missing
  }
  let saved_reply_request = match reply_request {
    Some(key) if attachment_hex(key, 32) =>
      if self.db.query(
          "SELECT 1 FROM document_comment_messages m JOIN document_comment_threads t ON t.id = m.thread_id WHERE t.document_id = ? AND t.id = ? AND m.id <> m.thread_id AND m.author_id = ? AND m.request_id = ?",
          [Text(document), Text(id), Text(user.id), Text("resolve:" + key)],
        )
        is [_] {
        Some(key)
      } else {
        None
      }
    _ => None
  }
  guard self.db.query(comment_threads_sql + " AND t.id = ?", [
      Text(document),
      Text(id),
    ])
    is [thread] else {
    raise AccountError::Missing
  }
  let rows = self.db.query(
    "SELECT m.rowid, m.id, " +
    comment_author_display +
    ", m.body, m.created_at, " +
    comment_author_id +
    " FROM document_comment_messages m " +
    comment_author_sql +
    " WHERE m.thread_id = ? AND m.id <> m.thread_id AND (CAST(? AS BIGINT) = 0 OR m.rowid < ?) ORDER BY m.rowid DESC LIMIT 51",
    [Text(id), Int64(before), Int64(before)],
  )
  let count = rows.length().min(50)
  {
    thread: comment_thread(thread),
    saved_reply_request,
    replies: rows[:count]
    .to_owned()
    .rev()
    .map(row => {
      let author_id = row.text(5)
      {
        id: row.text(1),
        author: row.text(2),
        author_id: if author_id.is_empty() {
          None
        } else {
          Some(author_id)
        },
        text: row.text(3),
        created_at: row.text(4),
      }
    }),
    next: if rows.length() > count {
      Some(rows[count - 1].int64(0).to_string())
    } else {
      None
    },
  }
}

///|
fn Store::require_comment_editor(
  self : Store,
  user : User,
  document : String,
) -> Unit raise {
  match self.document_access(user, document) {
    None => raise AccountError::Missing
    Some({ can_edit: false, .. }) => raise AccountError::Forbidden
    Some(_) => ()
  }
}

///|
fn Store::comment_quote(
  self : Store,
  document : String,
  target : CommentTarget,
) -> (String, Int32) raise {
  guard target.anchor.length() <= 172 && target.focus.length() <= 172 else {
    raise AccountError::Invalid("commentAnchor")
  }
  let (anchor, focus) = (
    @base64.decode(target.anchor),
    @base64.decode(target.focus),
  ) catch {
    _ => raise AccountError::Invalid("commentAnchor")
  }
  guard self.db.query(
      "SELECT state, revision FROM document_states WHERE document_id = ?",
      [Text(document)],
    )
    is [row] else {
    raise AccountError::Invalid("commentAnchor")
  }
  let session = match
    @collab.Session::join(client_id=fresh_client(), row.blob_by("state")) {
    Ok(session) => session
    Err(_) => fail("Cannot load saved document for a comment")
  }
  defer session.destroy()
  guard session.resolve_text_range(anchor, focus) is Some(range) else {
    raise AccountError::Invalid("commentAnchor")
  }
  let quote = StringBuilder()
  for index, char in range.text.iter() {
    if index == 240 {
      quote.write_char('…')
      break
    }
    quote.write_char(char)
  }
  (quote.to_string(), row.int_by("revision"))
}

///|
fn Store::insert_comment_thread(
  self : Store,
  id : String,
  document : String,
  anchor : String,
  focus : String,
  quote : String,
  revision : Int32,
) -> Unit raise {
  self.db.execute(
    "INSERT INTO document_comment_threads(id, document_id, anchor, focus, quote, document_revision) VALUES (?, ?, ?, ?, ?, ?)",
    [
      Text(id),
      Text(document),
      Text(anchor),
      Text(focus),
      Text(quote),
      Int(revision),
    ],
  )
  |> ignore
}

///|
fn Store::insert_comment_message(
  self : Store,
  id : String,
  thread : String,
  author : String,
  request : String,
  body : String,
) -> Unit raise {
  self.db.execute(
    "INSERT INTO document_comment_messages(id, thread_id, author_id, request_id, body) VALUES (?, ?, ?, ?, ?)",
    [Text(id), Text(thread), Text(author), Text(request), Text(body)],
  )
  |> ignore
}

///|
/// One request key identifies one message, including retries after a lost reply.
pub fn Store::post_document_comment(
  self : Store,
  user : User,
  document : String,
  request_id : String,
  text : String,
  thread~ : String? = None,
  target~ : CommentTarget? = None,
) -> String raise {
  self.write_document_comment(
    user, document, request_id, text, thread, target, false,
  ).0
}

///|
pub fn Store::reply_and_resolve_document_comment(
  self : Store,
  user : User,
  document : String,
  thread : String,
  request_id : String,
  text : String,
) -> (String, Bool) raise {
  self.write_document_comment(
    user,
    document,
    request_id,
    text,
    Some(thread),
    None,
    true,
  )
}

///|
fn Store::write_document_comment(
  self : Store,
  user : User,
  document : String,
  request_id : String,
  text : String,
  thread : String?,
  target : CommentTarget?,
  resolve : Bool,
) -> (String, Bool) raise {
  let text = text.trim().to_owned()
  guard thread is None || target is None else {
    raise AccountError::Invalid("commentAnchor")
  }
  guard !text.is_empty() &&
    text.length() <= 4000 &&
    !text.contains_char('\u0000') &&
    attachment_hex(request_id, 32) else {
    raise AccountError::Invalid("comment")
  }
  let anchor = target.map(value => value.anchor).unwrap_or("")
  let focus = target.map(value => value.focus).unwrap_or("")
  self.db.begin_write()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  self.require_comment_editor(user, document)
  // Keep the resolution on the same request key so a retry cannot reapply
  // it after someone has reopened the thread.
  let resolve_key = "resolve:" + request_id
  if self.db.query(
      "SELECT m.id, m.thread_id, m.body, t.document_id, t.anchor, t.focus, m.request_id, t.resolved FROM document_comment_messages m JOIN document_comment_threads t ON t.id = m.thread_id WHERE m.author_id = ? AND m.request_id IN (?, ?)",
      [Text(user.id), Text(request_id), Text(resolve_key)],
    )
    is [existing] {
    let id = existing.text(0)
    let same_target = match thread {
      Some(thread) => existing.text(1) == thread && id != thread
      None =>
        existing.text(1) == id &&
        existing.text(4) == anchor &&
        existing.text(5) == focus
    }
    guard same_target &&
      existing.text(2) == text &&
      existing.text(3) == document else {
      raise AccountError::Conflict
    }
    let resolved = if resolve && existing.text(6) == request_id {
      // The reply may have reached the server before the writer chose to resolve.
      self.db.execute(
        "UPDATE document_comment_messages SET request_id = ? WHERE id = ?",
        [Text(resolve_key), Text(id)],
      )
      |> ignore
      self.set_comment_resolved(document, existing.text(1), true)
      true
    } else {
      existing.int(7) == 1
    }
    self.db.commit()
    committed = true
    return (id, resolved)
  }
  let id = random_hex(16)
  let thread_id = match thread {
    Some(thread) => {
      guard self.db.query(
          "SELECT resolved FROM document_comment_threads WHERE document_id = ? AND id = ?",
          [Text(document), Text(thread)],
        )
        is [row] else {
        raise AccountError::Missing
      }
      guard row.int(0) == 0 else { raise AccountError::Conflict }
      thread
    }
    None => {
      let (quote, revision) = match target {
        Some(target) => self.comment_quote(document, target)
        None => ("", 0)
      }
      self.insert_comment_thread(id, document, anchor, focus, quote, revision)
      id
    }
  }
  let key = if resolve { resolve_key } else { request_id }
  self.insert_comment_message(id, thread_id, user.id, key, text)
  self.record_comment_notifications(user, document, thread_id, id, text)
  if resolve {
    self.set_comment_resolved(document, thread_id, true)
  }
  self.db.commit()
  committed = true
  (id, resolve)
}

///|
pub fn Store::resolve_document_comment(
  self : Store,
  user : User,
  document : String,
  thread : String,
  resolved : Bool,
) -> Unit raise {
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  self.require_comment_editor(user, document)
  self.set_comment_resolved(document, thread, resolved)
  self.db.commit()
  committed = true
}

///|
fn Store::set_comment_resolved(
  self : Store,
  document : String,
  thread : String,
  resolved : Bool,
) -> Unit raise {
  let result = self.db.execute(
    "UPDATE document_comment_threads SET resolved = ? WHERE id = ? AND document_id = ?",
    [Int(if resolved { 1 } else { 0 }), Text(thread), Text(document)],
  )
  guard result.rows_affected == 1L else { raise AccountError::Missing }
}
