///|
#derive(ToJson)
pub(all) struct AccountMail {
  id : String
  recipient : String
  subject : String
  body : String
}

///|
/// Claim in the single service worker, with a lease so a restart can retry.
pub fn Store::next_account_mail(self : Store) -> AccountMail? raise {
  self.db.execute(
    "UPDATE account_email_outbox SET status='pending' WHERE status='sending' AND next_attempt<=unixepoch()",
    [],
  )
  |> ignore
  self.db.execute(
    "UPDATE account_email_outbox SET status='cancelled',body='' WHERE status='pending' AND purpose IN ('register','reset') AND NOT EXISTS (SELECT 1 FROM account_challenges c WHERE c.id=reference AND c.used_at IS NULL AND c.expires_at>unixepoch())",
    [],
  )
  |> ignore
  self.db.execute(
    "UPDATE account_email_outbox SET status='cancelled',body='' WHERE status='pending' AND purpose='invitation' AND NOT EXISTS (SELECT 1 FROM space_invitations i WHERE i.id=reference AND i.status='pending' AND i.expires_at>unixepoch())",
    [],
  )
  |> ignore
  let rows = self.db.query(
    "SELECT id,recipient,subject,body FROM account_email_outbox WHERE status='pending' AND attempts<8 AND next_attempt<=unixepoch() ORDER BY created_at,id LIMIT 1",
    [],
  )
  guard rows is [row] else { return None }
  let id = row.text_by("id")
  self.db.execute(
    "UPDATE account_email_outbox SET status='sending',attempts=attempts+1,next_attempt=unixepoch()+300 WHERE id=?",
    [Text(id)],
  )
  |> ignore
  Some({
    id,
    recipient: row.text_by("recipient"),
    subject: row.text_by("subject"),
    body: row.text_by("body"),
  })
}

///|
pub fn Store::complete_account_mail(
  self : Store,
  id : String,
  success : Bool,
) -> Unit raise {
  if success {
    self.db.execute(
      "UPDATE account_email_outbox SET status='sent',body='',sent_at=unixepoch() WHERE id=? AND status='sending'",
      [Text(id)],
    )
    |> ignore
  } else {
    self.db.execute(
      "UPDATE account_email_outbox SET status=CASE WHEN attempts>=8 THEN 'failed' ELSE 'pending' END,next_attempt=unixepoch()+MIN(attempts,8)*60 WHERE id=? AND status='sending'",
      [Text(id)],
    )
    |> ignore
  }
}
