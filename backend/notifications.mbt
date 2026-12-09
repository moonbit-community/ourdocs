///|
// A row also remembers an occurrence that could not be delivered. Redo or
// regranting access must not change the outcome of the original insertion.
let notification_schema : String =
  #|CREATE TABLE IF NOT EXISTS document_mentions (
  #|  id INTEGER PRIMARY KEY AUTOINCREMENT,
  #|  document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  #|  mention_id TEXT NOT NULL,
  #|  recipient_id TEXT REFERENCES users(id) ON DELETE CASCADE,
  #|  actor_id TEXT REFERENCES users(id) ON DELETE SET NULL,
  #|  created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ','now')),
  #|  read_at TEXT,
  #|  deliver_at INTEGER NOT NULL DEFAULT 0,
  #|  todo_preview TEXT NOT NULL DEFAULT '',
  #|  UNIQUE(document_id, mention_id)
  #|);
  #|CREATE INDEX IF NOT EXISTS document_mentions_recipient ON document_mentions(recipient_id, id DESC);
  #|CREATE INDEX IF NOT EXISTS document_mentions_unread ON document_mentions(recipient_id, id DESC) WHERE read_at IS NULL;

///|
let mention_cooldown_seconds = 300

///|
fn Store::initialize_notifications(self : Store) -> Unit raise {
  self.db.begin_write()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  self.db.exec_script(notification_schema)
  // Existing inbox entries are already delivered. A zero deadline preserves
  // their visibility and prevents a later edit from canceling them.
  if self.db
    .query(
      "SELECT 1 FROM pragma_table_info('document_mentions') WHERE name = 'deliver_at'",
      [],
    )
    .is_empty() {
    self.db.exec_script(
      "ALTER TABLE document_mentions ADD COLUMN deliver_at INTEGER NOT NULL DEFAULT 0;",
    )
  }
  if self.db
    .query(
      "SELECT 1 FROM pragma_table_info('document_mentions') WHERE name = 'todo_preview'",
      [],
    )
    .is_empty() {
    self.db.exec_script(
      "ALTER TABLE document_mentions ADD COLUMN todo_preview TEXT NOT NULL DEFAULT '';",
    )
  }
  self.db.exec_script(mention_email_schema)
  self.initialize_comment_notifications()
  self.db.commit()
  committed = true
}

///|
// The document is aliased as d. Account IDs are SQL expressions supplied by
// callers here, never strings from a request.
fn document_space_member_sql(account : String) -> String {
  "EXISTS (SELECT 1 FROM space_members m WHERE m.space_id = d.space_id AND m.user_id = " +
  account +
  ")"
}

///|
fn document_audience_sql(account : String) -> String {
  "(" +
  document_space_member_sql(account) +
  " OR EXISTS (SELECT 1 FROM document_share_grants g WHERE g.document_id = d.id AND g.user_id = " +
  account +
  ")) AND NOT EXISTS (SELECT 1 FROM document_trash t WHERE t.document_id = d.id)"
}

///|
// Invitations are addressed to verified account emails. They make someone
// discoverable in this document, without granting access or delivery.
let active_mention_invitation : String = "i.status = 'pending' AND i.expires_at > unixepoch() AND p.verified_at > 0"

///|
#derive(ToJson)
pub(all) struct MentionCandidate {
  id : String
  name : String
  handle : String
}

///|
pub fn Store::mention_candidates(
  self : Store,
  user : User,
  id : String,
  query : String,
) -> Array[MentionCandidate] raise {
  guard self.document_access(user, id) is Some({ can_edit: true, .. }) else {
    raise AccountError::Missing
  }
  if query.length() > 100 {
    raise AccountError::Invalid("query")
  }
  self.db
  .query(
    "WITH target AS (SELECT id, space_id FROM documents WHERE id = ?), audience(id) AS (SELECT m.user_id FROM target d JOIN space_members m ON m.space_id = d.space_id UNION SELECT g.user_id FROM target d JOIN document_share_grants g ON g.document_id = d.id UNION SELECT p.user_id FROM target d JOIN space_invitations i ON i.space_id = d.space_id JOIN account_emails p ON p.email = i.email WHERE " +
    active_mention_invitation +
    ") SELECT u.id, u.display_name, u.username FROM audience a JOIN users u ON u.id = a.id WHERE (instr(lower(u.display_name), lower(?)) > 0 OR instr(lower(u.username), lower(?)) > 0) ORDER BY (instr(lower(u.display_name), lower(?)) = 1) DESC, u.display_name COLLATE NOCASE, u.id LIMIT 8",
    [Text(id), Text(query), Text(query), Text(query)],
  )
  .map(row => { id: row.text(0), name: row.text(1), handle: row.text(2), })
}

///|
#derive(ToJson)
pub(all) struct MentionProfile {
  name : String
  handle : String
  has_avatar : Bool
  access : String
}

///|
// Only readers of the document may inspect profiles. The target can have
// access or be an invited account; the invitation email is never returned.
let mention_profile_scope : String = " FROM users u JOIN documents d ON d.id = ? JOIN users viewer ON viewer.id = ? WHERE u.id = ? AND " +
  document_audience_sql("viewer.id") +
  " AND ((" +
  document_audience_sql("u.id") +
  ") OR EXISTS(SELECT 1 FROM space_invitations i JOIN account_emails p ON p.email = i.email WHERE i.space_id = d.space_id AND p.user_id = u.id AND " +
  active_mention_invitation +
  "))"

///|
pub fn Store::mention_profile(
  self : Store,
  user : User,
  document : String,
  person : String,
) -> MentionProfile? raise {
  self.db
  .query(
    "SELECT u.display_name, u.username, EXISTS(SELECT 1 FROM user_avatars a WHERE a.user_id = u.id), CASE WHEN " +
    document_space_member_sql("u.id") +
    " THEN 'member' WHEN " +
    document_audience_sql("u.id") +
    " THEN 'shared' ELSE 'invited' END" +
    mention_profile_scope,
    [Text(document), Text(user.id), Text(person)],
  )
  .get(0)
  .map(row => {
    name: row.text(0),
    handle: row.text(1),
    has_avatar: row.int(2) == 1,
    access: row.text(3),
  })
}

///|
pub fn Store::mention_avatar(
  self : Store,
  user : User,
  document : String,
  person : String,
) -> Bytes? raise {
  guard self.db.query(
      "SELECT (SELECT a.content FROM user_avatars a WHERE a.user_id = u.id)" +
      mention_profile_scope +
      " AND EXISTS(SELECT 1 FROM user_avatars a WHERE a.user_id = u.id)",
      [Text(document), Text(user.id), Text(person)],
    )
    is [row] else {
    return None
  }
  Some(row.blob(0))
}

///|
priv struct MentionOccurrence {
  user_id : String
  todo_preview : String
}

///|
fn mention_todo_preview(leaf : @core.Leaf) -> String {
  guard leaf.kind.is_todo() else { return "" }
  let text = leaf.runs.map(run => run.text).join("")
  let preview = StringBuilder()
  for index, ch in text.trim().iter() {
    if index == 240 {
      preview.write_char('…')
      break
    }
    preview.write_char(
      if ch < ' ' ||
        (ch >= '\u007f' && ch <= '\u009f') ||
        ch == '\u2028' ||
        ch == '\u2029' {
        ' '
      } else {
        ch
      },
    )
  }
  preview.to_string()
}

///|
fn mention_occurrences(
  document : @core.Document,
) -> Map[String, MentionOccurrence] {
  let occurrences : Map[String, MentionOccurrence] = Map([])
  for leaf in document.leaves() {
    if leaf.kind.is_code() {
      continue
    }
    let spans = @core.mention_spans(leaf.runs)
    if spans.is_empty() {
      continue
    }
    let todo_preview = mention_todo_preview(leaf)
    for span in spans {
      let mention = span.2
      if !occurrences.contains(mention.id) {
        occurrences[mention.id] = { user_id: mention.user_id, todo_preview, }
      }
    }
  }
  occurrences
}

///|
fn Store::reconcile_mentions(
  self : Store,
  actor : User,
  document : String,
  previous : Map[String, MentionOccurrence],
  mentions : Map[String, MentionOccurrence],
) -> Unit raise {
  for id, _ in previous {
    if !mentions.contains(id) {
      // Keep the occurrence ID so undoing a deletion cannot reschedule it.
      self.db.execute(
        "UPDATE document_mentions SET recipient_id = NULL, todo_preview = '' WHERE document_id = ? AND mention_id = ? AND recipient_id IS NOT NULL AND deliver_at > unixepoch()",
        [Text(document), Text(id)],
      )
      |> ignore
    }
  }
  for id, mention in mentions {
    if previous.get(id) is Some(prior) {
      // Let the writer finish the task text during the cooldown.
      if prior.todo_preview != mention.todo_preview {
        self.db.execute(
          "UPDATE document_mentions SET todo_preview = ? WHERE document_id = ? AND mention_id = ? AND recipient_id = ? AND deliver_at > unixepoch()",
          [
            Text(mention.todo_preview),
            Text(document),
            Text(id),
            Text(mention.user_id),
          ],
        )
        |> ignore
      }
      continue
    }
    // Remember the occurrence even without an eligible recipient. Accepting an
    // invitation later (or undoing and redoing) never reschedules this mention.
    self.db.execute(
      "INSERT INTO document_mentions(document_id, mention_id, actor_id, recipient_id, deliver_at, todo_preview) SELECT d.id, ?, ?, recipient.id, unixepoch() + ?, CASE WHEN recipient.id IS NULL THEN '' ELSE ? END FROM documents d LEFT JOIN users recipient ON recipient.id = ? AND recipient.id <> ? AND " +
      document_audience_sql("recipient.id") +
      " WHERE d.id = ? ON CONFLICT(document_id, mention_id) DO NOTHING",
      [
        Text(id),
        Text(actor.id),
        Int(mention_cooldown_seconds),
        Text(mention.todo_preview),
        Text(mention.user_id),
        Text(actor.id),
        Text(document),
      ],
    )
    |> ignore
  }
}

///|
// Positive IDs are original mentions. Negative IDs identify comment events.
let inbox_sources : String =
  #|WITH inbox AS (
  #|  SELECT id, document_id, mention_id, actor_id, recipient_id, created_at, read_at,
  #|         todo_preview, '' AS thread_id, '' AS comment_kind
  #|  FROM document_mentions WHERE recipient_id = ? AND deliver_at <= unixepoch()
  #|  UNION ALL
  #|  SELECT -n.id, t.document_id, '', m.author_id, n.recipient_id, n.created_at,
  #|         n.read_at, '', t.id, n.kind
  #|  FROM document_comment_notifications n
  #|  JOIN document_comment_messages m ON m.id = n.message_id
  #|  JOIN document_comment_threads t ON t.id = m.thread_id
  #|  WHERE n.recipient_id = ? AND ?
  #|)

///|
let visible_notifications : String = " FROM inbox n JOIN documents d ON d.id = n.document_id WHERE " +
  document_audience_sql("n.recipient_id")

///|
#derive(ToJson)
pub(all) struct Notification {
  id : String
  document_id : String
  title : String
  mention_id : String
  actor : String
  created_at : String
  unread : Bool
  todo_preview : String?
  thread_id : String?
  comment_kind : String?
}

///|
#derive(ToJson)
pub(all) struct NotificationPage {
  items : Array[Notification]
  unread : Int32
  next : String?
}

///|
pub fn Store::notifications(
  self : Store,
  user : User,
  before : Int64,
  unread_only : Bool,
  summary~ : Bool = false,
  include_comments~ : Bool = false,
) -> NotificationPage raise {
  let comment_flag : @moondb.Value = Int(if include_comments { 1 } else { 0 })
  let unread = self.db.query(
    inbox_sources +
    " SELECT count(*)" +
    visible_notifications +
    " AND n.read_at IS NULL",
    [Text(user.id), Text(user.id), comment_flag],
  )[0].int(0)
  if summary {
    return { items: [], unread, next: None, }
  }
  let cursor = if include_comments {
    "(n.created_at, abs(n.id), n.id) < (SELECT created_at, abs(id), id FROM inbox WHERE id = ?)"
  } else {
    "n.id < ?"
  }
  let order = if include_comments {
    "n.created_at DESC, abs(n.id) DESC, n.id DESC"
  } else {
    "n.id DESC"
  }
  let rows = self.db.query(
    inbox_sources +
    " SELECT CAST(n.id AS TEXT), d.id, d.title, n.mention_id, COALESCE((SELECT u.display_name FROM users u WHERE u.id = n.actor_id), ''), n.created_at, n.read_at IS NULL, n.todo_preview, n.thread_id, n.comment_kind" +
    visible_notifications +
    " AND (? = 0 OR " +
    cursor +
    ") AND (? = 0 OR n.read_at IS NULL) ORDER BY " +
    order +
    " LIMIT 31",
    [
      Text(user.id),
      Text(user.id),
      comment_flag,
      Int64(before),
      Int64(before),
      Int(if unread_only { 1 } else { 0 }),
    ],
  )
  let items : Array[Notification] = []
  for i, row in rows {
    if i == 30 {
      break
    }
    let preview = row.text(7)
    let thread = row.text(8)
    items.push({
      id: row.text(0),
      document_id: row.text(1),
      title: row.text(2),
      mention_id: row.text(3),
      actor: row.text(4),
      created_at: row.text(5),
      unread: row.int(6) == 1,
      todo_preview: if preview.is_empty() {
        None
      } else {
        Some(preview)
      },
      thread_id: if thread.is_empty() {
        None
      } else {
        Some(thread)
      },
      comment_kind: if thread.is_empty() {
        None
      } else {
        Some(row.text(9))
      },
    })
  }
  {
    items,
    unread,
    next: if rows.length() > 30 {
      items.last().map(item => item.id)
    } else {
      None
    },
  }
}

///|
pub fn Store::read_notifications(
  self : Store,
  user : User,
  id : Int64?,
  include_comments~ : Bool = false,
) -> Unit raise {
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  let bindings : Array[@moondb.Value] = [
    Text(user.id),
    Text(user.id),
    Int(if include_comments { 1 } else { 0 }),
  ]
  let filter = if id is Some(id) {
    bindings.push(Int64(id))
    " AND n.id = ?"
  } else {
    ""
  }
  self.db.execute(
    inbox_sources +
    " UPDATE document_mentions SET read_at = strftime('%Y-%m-%dT%H:%M:%SZ', 'now') WHERE id IN (SELECT n.id" +
    visible_notifications +
    " AND n.id > 0 AND n.read_at IS NULL" +
    filter +
    ")",
    bindings,
  )
  |> ignore
  if include_comments {
    self.db.execute(
      inbox_sources +
      " UPDATE document_comment_notifications SET read_at = strftime('%Y-%m-%dT%H:%M:%SZ', 'now') WHERE id IN (SELECT -n.id" +
      visible_notifications +
      " AND n.id < 0 AND n.read_at IS NULL" +
      filter +
      ")",
      bindings,
    )
    |> ignore
  }
  self.db.commit()
  committed = true
}
