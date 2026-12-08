///|
let account_emails_schema : String =
  #|CREATE TABLE IF NOT EXISTS account_emails (
  #| email TEXT NOT NULL PRIMARY KEY COLLATE NOCASE,
  #| user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  #| verified_at INTEGER NOT NULL CHECK(verified_at>0)
  #|);
  #|CREATE INDEX IF NOT EXISTS account_emails_user ON account_emails(user_id,verified_at,email);
  #|CREATE TABLE IF NOT EXISTS account_email_challenges (
  #| id TEXT PRIMARY KEY, user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  #| email TEXT NOT NULL COLLATE NOCASE, token_hash TEXT NOT NULL UNIQUE,
  #| created_at INTEGER NOT NULL DEFAULT(unixepoch()), expires_at INTEGER NOT NULL, used_at INTEGER
  #|);
  #|CREATE INDEX IF NOT EXISTS account_email_challenges_email ON account_email_challenges(email,created_at);
  #|CREATE INDEX IF NOT EXISTS account_email_challenges_user ON account_email_challenges(user_id);
  #|CREATE TRIGGER IF NOT EXISTS account_profiles_record_email
  #|AFTER INSERT ON account_profiles WHEN NEW.verified_at>0 BEGIN
  #| INSERT INTO account_emails(email,user_id,verified_at) VALUES(NEW.email,NEW.user_id,NEW.verified_at)
  #| ON CONFLICT(email) DO NOTHING;
  #| SELECT RAISE(ABORT,'Account email is already linked')
  #| WHERE NOT EXISTS(SELECT 1 FROM account_emails WHERE email=NEW.email AND user_id=NEW.user_id);
  #|END;
  #|INSERT INTO account_emails(email,user_id,verified_at)
  #| SELECT email,user_id,verified_at FROM account_profiles WHERE verified_at>0 ON CONFLICT(email) DO NOTHING;

///|
#derive(ToJson)
pub(all) struct AccountEmail {
  address : String
  primary : Bool
}

///|
fn Store::email_taken(self : Store, email : String) -> Bool raise {
  !self.db
  .query("SELECT 1 FROM account_emails WHERE email=?", [Text(email)])
  .is_empty()
}

///|
pub fn Store::account_emails(
  self : Store,
  user : User,
) -> Array[AccountEmail] raise {
  self.db
  .query(
    "SELECT e.email,CASE WHEN e.email=p.email THEN 1 ELSE 0 END AS is_primary FROM account_emails e LEFT JOIN account_profiles p ON p.user_id=e.user_id AND p.verified_at>0 WHERE e.user_id=? ORDER BY is_primary DESC,e.verified_at,e.email",
    [Text(user.id)],
  )
  .map(row => { address: row.text(0), primary: row.int(1) == 1, })
}

///|
pub fn Store::begin_email_binding(
  self : Store,
  user : User,
  requested : String,
  current_password : String,
) -> Unit raise {
  let email = normalize_email(requested)
  guard valid_email(email) else { raise AccountError::Invalid("email") }
  self.begin_account_write()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  self.verify_current_password(user, current_password)
  guard !self.email_taken(email) else {
    raise AccountError::ConflictOn("emailTaken")
  }
  let row = self.db.query(
      "SELECT count(*),CASE WHEN MAX(created_at)>unixepoch()-60 THEN 1 ELSE 0 END FROM account_email_challenges WHERE email=? AND created_at>unixepoch()-3600",
      [Text(email)],
    )[0]
  guard row.int(0) < 5 && row.int(1) == 0 else { raise AccountError::Limited }
  let id = random_hex(16)
  let code = random_hex(16)
  self.db.execute(
    "INSERT INTO account_email_challenges(id,user_id,email,token_hash,expires_at) VALUES(?,?,?,?,unixepoch()+1800)",
    [Text(id), Text(user.id), Text(email), Text(token_hash(code))],
  )
  |> ignore
  self.queue_account_email(
    email,
    "Verify an email address for Ourdocs",
    "Your Ourdocs verification code is: \{code}\n\nEnter it in your Security settings to link this email address. The code expires in 30 minutes. If you did not request this, ignore this message.",
    "bind-email",
    id,
  )
  self.db.commit()
  committed = true
}

///|
pub fn Store::finish_email_binding(
  self : Store,
  user : User,
  requested : String,
  code : String,
) -> Array[AccountEmail] raise {
  let email = normalize_email(requested)
  let code = code.trim().to_owned().to_lower()
  guard valid_email(email) && valid_account_code(code) else {
    raise AccountError::Invalid("code")
  }
  self.begin_account_write()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  let rows = self.db.query(
    "SELECT 1 FROM account_email_challenges WHERE email=? AND user_id=? AND token_hash=? AND used_at IS NULL AND expires_at>unixepoch()",
    [Text(email), Text(user.id), Text(token_hash(code))],
  )
  guard !rows.is_empty() else { raise AccountError::Invalid("code") }
  guard !self.email_taken(email) else {
    raise AccountError::ConflictOn("emailTaken")
  }
  let primary = self.user_email(user)
  self.db.execute(
    "INSERT INTO account_emails(email,user_id,verified_at) VALUES(?,?,unixepoch())",
    [Text(email), Text(user.id)],
  )
  |> ignore
  if primary is Some(primary) {
    self.queue_account_email(
      primary,
      "An email address was added to your Ourdocs account",
      "A new sign-in address was verified in your Security settings. If this was not you, reset your password and review your email addresses.",
      "email-added",
      user.id,
    )
  } else {
    // Keep the default notification address in the existing profile table.
    self.db.execute(
      "INSERT INTO account_profiles(user_id,email,verified_at) VALUES(?,?,unixepoch()) ON CONFLICT(user_id) DO UPDATE SET email=excluded.email,verified_at=excluded.verified_at",
      [Text(user.id), Text(email)],
    )
    |> ignore
  }
  self.consume_email_bindings("email=?", [Text(email)])
  self.consume_account_challenges("purpose='register' AND email=?", [
    Text(email),
  ])
  let addresses = self.account_emails(user)
  self.db.commit()
  committed = true
  addresses
}

///|
pub fn Store::remove_account_email(
  self : Store,
  user : User,
  requested : String,
  current_password : String,
) -> Array[AccountEmail] raise {
  let email = normalize_email(requested)
  guard valid_email(email) else { raise AccountError::Invalid("email") }
  self.begin_account_write()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  self.verify_current_password(user, current_password)
  let addresses = self.account_emails(user)
  guard addresses
    .filter(address => normalize_email(address.address) == email)
    .get(0)
    is Some(address) else {
    return addresses
  }
  guard addresses.length() > 1 else {
    raise AccountError::ConflictOn("lastEmail")
  }
  self.db.execute("DELETE FROM account_emails WHERE user_id=? AND email=?", [
    Text(user.id),
    Text(email),
  ])
  |> ignore
  if address.primary {
    self.db.execute(
      "UPDATE account_profiles SET (email,verified_at)=(SELECT email,verified_at FROM account_emails WHERE user_id=? ORDER BY verified_at,email LIMIT 1) WHERE user_id=?",
      [Text(user.id), Text(user.id)],
    )
    |> ignore
    let primary = self.user_email(user).unwrap()
    self.db.execute(
      "UPDATE account_email_outbox SET recipient=? WHERE purpose='missed_mentions' AND status='pending' AND reference=? AND recipient=? COLLATE NOCASE",
      [Text(primary), Text(user.id), Text(email)],
    )
    |> ignore
  }
  self.consume_account_challenges(
    "purpose='reset' AND user_id=? AND email=? COLLATE NOCASE",
    [Text(user.id), Text(email)],
  )
  self.queue_account_email(
    address.address,
    "An email address was removed from your Ourdocs account",
    "This address was removed in Security settings and can no longer be used to sign in or reset the password. If this was not you, contact the site administrator.",
    "email-removed",
    user.id,
  )
  let next = self.account_emails(user)
  self.db.commit()
  committed = true
  next
}

///|
fn Store::consume_email_bindings(
  self : Store,
  predicate : String,
  values : Array[@moondb.Value],
) -> Unit raise {
  self.db.execute(
    "UPDATE account_email_outbox SET body='',status=CASE WHEN status='pending' THEN 'cancelled' ELSE status END WHERE purpose='bind-email' AND reference IN (SELECT id FROM account_email_challenges WHERE " +
    predicate +
    ")",
    values,
  )
  |> ignore
  self.db.execute(
    "UPDATE account_email_challenges SET used_at=unixepoch() WHERE used_at IS NULL AND " +
    predicate,
    values,
  )
  |> ignore
}

///|
fn Store::consume_password_challenges(
  self : Store,
  user_id : String,
) -> Unit raise {
  self.consume_account_challenges("purpose='reset' AND user_id=?", [
    Text(user_id),
  ])
  self.consume_email_bindings("user_id=?", [Text(user_id)])
}
