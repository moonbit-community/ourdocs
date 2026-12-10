///|
fn comment_username_char(char : Char) -> Bool {
  char.is_ascii_alphabetic() ||
  char.is_ascii_digit() ||
  char == '_' ||
  char == '-'
}

///|
fn comment_mentions(text : String) -> Set[String] {
  let chars = text.iter().to_array()
  let handles : Set[String] = Set([])
  let mut index = 0
  while index < chars.length() && handles.length() < 20 {
    let boundary = index == 0 ||
      ({
        let prior = chars[index - 1]
        !comment_username_char(prior) && !"@+.".contains_char(prior)
      })
    if chars[index] == '@' && boundary {
      index += 1
      let start = index
      let name = StringBuilder()
      while index < chars.length() && comment_username_char(chars[index]) {
        if index - start < 32 {
          name.write_char(chars[index])
        }
        index += 1
      }
      if index - start >= 3 && index - start <= 32 {
        handles.insert(name.to_string().to_lower())
      }
    } else {
      index += 1
    }
  }
  handles
}

///|
fn Store::upgrade_sqlite_comment_notifications(self : Store) -> Unit raise {
  let legacy = self.db.query(
      "SELECT sql FROM sqlite_schema WHERE type = 'table' AND name = 'document_comment_notifications'",
      [],
    )
    is [row] &&
    !row.text(0).contains("'comment'")
  if legacy {
    self.db.exec_script(
      (
        #|ALTER TABLE document_comment_notifications RENAME TO legacy_comment_notifications;
        #|DROP INDEX comment_notifications_by_recipient;
      ),
    )
  }
  self.db.exec_script(comment_notifications_schema)
  if legacy {
    // Keep notification IDs, read state, and the high-water mark for deleted IDs.
    self.db.exec_script(
      (
        #|INSERT INTO document_comment_notifications(id, message_id, recipient_id, kind, created_at, read_at)
        #|  SELECT id, message_id, recipient_id, kind, created_at, read_at FROM legacy_comment_notifications;
        #|DELETE FROM sqlite_sequence WHERE name = 'document_comment_notifications';
        #|INSERT INTO sqlite_sequence(name, seq)
        #|  SELECT 'document_comment_notifications', seq FROM sqlite_sequence WHERE name = 'legacy_comment_notifications';
        #|DROP TABLE legacy_comment_notifications;
      ),
    )
  }
}

///|
fn Store::upgrade_postgres_comment_notifications(self : Store) -> Unit raise {
  // The expanded constraint preserves the schema version for binary rollback.
  let legacy = self.db.query(
      (
        #|SELECT pg_get_constraintdef(oid)
        #|FROM pg_constraint
        #|WHERE conrelid = 'document_comment_notifications'::regclass
        #|  AND conname = 'document_comment_notifications_kind_check'
      ),
      [],
    )
    is [row] &&
    !row.text(0).contains("'comment'")
  if legacy {
    self.db.exec_script(
      (
        #|ALTER TABLE document_comment_notifications
        #|  DROP CONSTRAINT document_comment_notifications_kind_check,
        #|  ADD CONSTRAINT document_comment_notifications_kind_check CHECK(kind IN ('comment', 'reply', 'mention'));
      ),
    )
  }
}

///|
/// Prefer a mention when a message targets the same person both ways.
fn Store::record_comment_notifications(
  self : Store,
  actor : User,
  document : String,
  thread : String,
  message : String,
  text : String,
) -> Unit raise {
  let allowed = " AND u.id <> ? AND " +
    document_audience_sql("u.id") +
    " ON CONFLICT(message_id, recipient_id) DO NOTHING"
  for handle in comment_mentions(text) {
    self.db.execute(
      "INSERT INTO document_comment_notifications(message_id, recipient_id, kind) SELECT ?, u.id, 'mention' FROM users u JOIN documents d ON d.id = ? WHERE u.username = ? COLLATE NOCASE" +
      allowed,
      [Text(message), Text(document), Text(handle), Text(actor.id)],
    )
    |> ignore
  }
  if message == thread {
    self.db.execute(
      (
        #|WITH target AS (SELECT id, space_id, author_id FROM documents WHERE id = ?),
        #|     recipients(id) AS (
        #|       SELECT author_id FROM target
        #|       UNION
        #|       SELECT c.user_id FROM document_contributors c JOIN target ON c.document_id = target.id
        #|     )
        #|INSERT INTO document_comment_notifications(message_id, recipient_id, kind)
        #|SELECT ?, u.id, 'comment'
        #|FROM target d CROSS JOIN recipients u
        #|WHERE u.id IS NOT NULL
      ) +
      allowed,
      [Text(document), Text(message), Text(actor.id)],
    )
    |> ignore
  } else {
    self.db.execute(
      "INSERT INTO document_comment_notifications(message_id, recipient_id, kind) SELECT ?, u.id, 'reply' FROM document_comment_messages m LEFT JOIN comment_import_messages cm ON cm.message_id = m.id LEFT JOIN comment_import_authors a ON a.id = cm.author_id JOIN users u ON u.id = COALESCE(m.author_id, a.user_id) JOIN documents d ON d.id = ? WHERE m.id = ?" +
      allowed,
      [Text(message), Text(document), Text(thread), Text(actor.id)],
    )
    |> ignore
  }
}
