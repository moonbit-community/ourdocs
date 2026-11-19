///|
let mention_email_schema : String =
  #|CREATE TABLE IF NOT EXISTS mention_email_preferences (
  #|  user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  #|  enabled_at INTEGER NOT NULL DEFAULT (unixepoch())
  #|);
  #|CREATE TABLE IF NOT EXISTS mention_email_items (
  #|  notification_id INTEGER PRIMARY KEY REFERENCES document_mentions(id) ON DELETE CASCADE,
  #|  mail_id TEXT NOT NULL REFERENCES account_email_outbox(id) ON DELETE CASCADE
  #|);
  #|CREATE INDEX IF NOT EXISTS mention_email_items_mail ON mention_email_items(mail_id);
  #|CREATE INDEX IF NOT EXISTS mention_email_recent ON account_email_outbox(reference,created_at) WHERE purpose='missed_mentions';
  #|CREATE INDEX IF NOT EXISTS mention_email_pending ON account_email_outbox(status) WHERE purpose='missed_mentions' AND status='pending';

///|
let missed_mention_email_age = 3600

///|
let missed_mention_eligible : String = "n.deliver_at > p.enabled_at AND n.deliver_at <= unixepoch()-? AND n.read_at IS NULL AND " +
  document_audience_sql("n.recipient_id")

///|
let unbatched_missed_mentions : String = " FROM document_mentions n JOIN documents d ON d.id=n.document_id WHERE n.recipient_id=p.user_id AND " +
  missed_mention_eligible +
  " AND NOT EXISTS(SELECT 1 FROM mention_email_items i WHERE i.notification_id=n.id)"

///|
/// Group eligible reminders by account, with at most one new email per hour.
/// The durable mapping prevents re-emailing items that remain unread.
pub fn Store::queue_missed_mention_mail(self : Store) -> Unit raise {
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  let rows = self.db.query(
    "SELECT p.user_id, a.email FROM mention_email_preferences p JOIN account_profiles a ON a.user_id=p.user_id AND a.verified_at>0 WHERE EXISTS(SELECT 1" +
    unbatched_missed_mentions +
    ") AND NOT EXISTS(SELECT 1 FROM account_email_outbox m WHERE m.purpose='missed_mentions' AND m.reference=p.user_id AND (COALESCE(m.sent_at,m.created_at)>unixepoch()-? OR (m.status='pending' AND m.attempts<8) OR m.status='sending')) ORDER BY p.user_id LIMIT 64",
    [Int(missed_mention_email_age), Int(missed_mention_email_age)],
  )
  for row in rows {
    let id = random_hex(16)
    // The outbox keeps only the delivery intent. Compose the digest at claim
    // time so a queued or retried message cannot include stale access.
    self.db.execute(
      "INSERT INTO account_email_outbox(id,recipient,subject,body,purpose,reference) VALUES (?,?,'','','missed_mentions',?)",
      [Text(id), Text(row.text(1)), Text(row.text(0))],
    )
    |> ignore
    self.db.execute(
      "INSERT INTO mention_email_items(notification_id,mail_id) SELECT n.id,? FROM mention_email_preferences p JOIN document_mentions n ON n.recipient_id=p.user_id JOIN documents d ON d.id=n.document_id WHERE p.user_id=? AND " +
      missed_mention_eligible +
      " AND NOT EXISTS(SELECT 1 FROM mention_email_items i WHERE i.notification_id=n.id) ORDER BY n.id LIMIT 30",
      [Text(id), Text(row.text(0)), Int(missed_mention_email_age)],
    )
    |> ignore
  }
  self.db.commit()
  committed = true
}

///|
// Recheck every item before every attempt, even within a partially eligible
// batch. Never place the generated document details back in the outbox.
fn Store::missed_mention_mail_content(
  self : Store,
  id : String,
  origin : String,
) -> (String, String)? raise {
  let rows = self.db.query(
    "SELECT d.id, d.title, n.mention_id, COALESCE(actor.display_name,''), n.todo_preview, COALESCE(s.language,'en') FROM mention_email_items i JOIN account_email_outbox m ON m.id=i.mail_id JOIN document_mentions n ON n.id=i.notification_id JOIN documents d ON d.id=n.document_id JOIN mention_email_preferences p ON p.user_id=n.recipient_id JOIN account_profiles a ON a.user_id=p.user_id LEFT JOIN users actor ON actor.id=n.actor_id LEFT JOIN user_settings s ON s.user_id=p.user_id WHERE i.mail_id=? AND p.user_id=m.reference AND a.verified_at>0 AND a.email=m.recipient AND " +
    missed_mention_eligible +
    " ORDER BY n.id DESC",
    [Text(id), Int(missed_mention_email_age)],
  )
  if rows.is_empty() {
    return None
  }
  let chinese = rows[0].text(5) == "zh"
  let subject = if chinese {
    "Ourdocs 有未读提及"
  } else {
    "Unread mentions in Ourdocs"
  }
  let base = origin.trim_end(chars="/").to_owned()
  let lines = rows.map(row => {
    let name = row.text(3)
    let title = row.text(1)
    let preview = row.text(4)
    let url = "\{base}/documents/\{row.text(0)}#mention-\{row.text(2)}"
    let message = if chinese {
      let actor = if name.is_empty() {
        "一位已离开的成员"
      } else {
        name
      }
      "\{actor} 在《\{title}》中提及了你。"
    } else {
      let actor = if name.is_empty() { "A former member" } else { name }
      "\{actor} mentioned you in “\{title}”."
    }
    let task = if preview.is_empty() {
      ""
    } else if chinese {
      "\n待办：\{preview}"
    } else {
      "\nTo-do: \{preview}"
    }
    "\{message}\{task}\n\{url}"
  })
  Some((subject, lines.join("\n\n")))
}
