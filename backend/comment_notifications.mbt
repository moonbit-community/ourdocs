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
/// Prefer a mention when a reply targets the same person both ways.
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
  if message != thread {
    self.db.execute(
      "INSERT INTO document_comment_notifications(message_id, recipient_id, kind) SELECT ?, u.id, 'reply' FROM document_comment_messages m LEFT JOIN comment_import_messages cm ON cm.message_id = m.id LEFT JOIN comment_import_authors a ON a.id = cm.author_id JOIN users u ON u.id = COALESCE(m.author_id, a.user_id) JOIN documents d ON d.id = ? WHERE m.id = ?" +
      allowed,
      [Text(message), Text(document), Text(thread), Text(actor.id)],
    )
    |> ignore
  }
}
