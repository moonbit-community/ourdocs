///|
#derive(Debug)
pub(all) suberror AccountError {
  Invalid(String)
  Conflict
  ConflictOn(String)
  Limited
  Missing
  Forbidden
}

///|
pub fn normalize_email(email : String) -> String {
  email.trim().to_owned().to_lower()
}

///|
pub fn valid_email(email : String) -> Bool {
  let parts = email.split("@").to_array()
  email.length() <= 254 &&
  parts.length() == 2 &&
  !parts[0].is_empty() &&
  parts[0].length() <= 64 &&
  !parts[0].has_prefix(".") &&
  !parts[0].has_suffix(".") &&
  !parts[0].contains("..") &&
  parts[1].contains(".") &&
  parts[1]
  .split(".")
  .all(label => {
    !label.is_empty() &&
    label.length() <= 63 &&
    !label.has_prefix("-") &&
    !label.has_suffix("-") &&
    label
    .iter()
    .all(ch => ch.is_ascii_alphabetic() || ch.is_ascii_digit() || ch == '-')
  }) &&
  email
  .iter()
  .all(ch => {
    ch.to_int() > 32 &&
    ch.to_int() < 127 &&
    !"<>(),;:\"\\[]".contains(ch.to_string())
  })
}

///|
pub fn valid_password(password : String) -> Bool {
  password.length() >= 8 &&
  @utf8.encode(password).length() <= 72 &&
  !password.contains("\u0000")
}

///|
fn valid_username(value : String) -> Bool {
  value.length() >= 3 &&
  value.length() <= 32 &&
  value
  .iter()
  .all(ch => {
    ch.is_ascii_alphabetic() || ch.is_ascii_digit() || ch == '_' || ch == '-'
  })
}

///|
fn valid_account_code(code : String) -> Bool {
  code.length() == 32 &&
  code.iter().all(ch => ch.is_ascii_digit() || (ch >= 'a' && ch <= 'f'))
}

///|
fn Store::verify_current_password(
  self : Store,
  user : User,
  current : String,
) -> Unit raise {
  let password = @utf8.encode(current)
  guard current.length() <= 100 &&
    password.length() <= 72 &&
    !current.contains("\u0000") else {
    raise AccountError::Invalid("currentPassword")
  }
  let rows = self.db.query("SELECT password_hash FROM users WHERE id=?", [
    Text(user.id),
  ])
  guard rows is [row] else { raise AccountError::Missing }
  let valid = @bcrypt.verify(password~, hashed=row.text(0)) catch { _ => false }
  guard valid else { raise AccountError::Invalid("currentPassword") }
}

///|
/// Reserve the write transaction before checking account identities and limits.
fn Store::begin_account_write(self : Store) -> Unit raise {
  self.db.execute("BEGIN IMMEDIATE", []) |> ignore
}

///|
/// Persistent bounded windows survive service restarts; keys never retain raw IPs.
pub fn Store::account_limit(
  self : Store,
  key : String,
  maximum : Int32,
  seconds : Int32,
) -> Bool raise {
  let key = token_hash(key)
  self.db.execute("DELETE FROM account_limits WHERE reset_at <= unixepoch()", [])
  |> ignore
  let updated = self.db.execute(
    "INSERT INTO account_limits(key,count,reset_at) VALUES (?,1,unixepoch()+?) ON CONFLICT(key) DO UPDATE SET count=count+1 WHERE count < ?",
    [Text(key), Int(seconds), Int(maximum)],
  )
  updated.rows_affected == 1L
}

///|
fn Store::challenge_allowed(
  self : Store,
  email : String,
  purpose : String,
) -> Bool raise {
  let rows = self.db.query(
    "SELECT count(*) AS count, COALESCE(MAX(created_at)>unixepoch()-60,0) AS cooling FROM account_challenges WHERE email=? AND purpose=? AND created_at>unixepoch()-3600",
    [Text(email), Text(purpose)],
  )
  rows[0].int_by("count") < 5 && rows[0].int_by("cooling") == 0
}

///|
fn Store::queue_account_email(
  self : Store,
  email : String,
  subject : String,
  body : String,
  purpose : String,
  reference : String,
) -> Unit raise {
  self.db.execute(
    "INSERT INTO account_email_outbox(id,recipient,subject,body,purpose,reference) VALUES (?,?,?,?,?,?)",
    [
      Text(random_hex(16)),
      Text(email),
      Text(subject),
      Text(body),
      Text(purpose),
      Text(reference),
    ],
  )
  |> ignore
}

///|
pub fn Store::begin_registration(
  self : Store,
  username : String,
  display_name : String,
  email : String,
  password : String,
) -> Unit raise {
  let username = username.trim().to_owned().to_lower()
  let display_name = display_name.trim().to_owned()
  let email = normalize_email(email)
  if !valid_username(username) {
    raise AccountError::Invalid("username")
  }
  if !valid_title(display_name) || display_name.length() > 80 {
    raise AccountError::Invalid("displayName")
  }
  if !valid_email(email) {
    raise AccountError::Invalid("email")
  }
  if !valid_password(password) {
    raise AccountError::Invalid("password")
  }
  let hash = password_hash(password)
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  if !self.db
    .query(
      "SELECT id FROM users WHERE username=? UNION ALL SELECT user_id FROM account_profiles WHERE email=?",
      [Text(username), Text(email)],
    )
    .is_empty() {
    raise AccountError::Conflict
  }
  if !self.challenge_allowed(email, "register") {
    raise AccountError::Limited
  }
  let code = random_hex(16)
  let id = random_hex(16)
  self.db.execute(
    "INSERT INTO account_challenges(id,purpose,email,username,display_name,password_hash,token_hash,expires_at) VALUES (?,'register',?,?,?,?,?,unixepoch()+1800)",
    [
      Text(id),
      Text(email),
      Text(username),
      Text(display_name),
      Text(hash),
      Text(token_hash(code)),
    ],
  )
  |> ignore
  self.queue_account_email(
    email,
    "Verify your Ourdocs account",
    "Your Ourdocs verification code is: \{code}\n\nEnter it on the Create account page. This code expires in 30 minutes. If you did not request an account, ignore this message.",
    "register",
    id,
  )
  self.db.commit()
  committed = true
}

///|
fn Store::insert_personal_space(
  self : Store,
  user_id : String,
  display_name : String,
) -> String raise {
  let id = "personal-" + user_id
  self.db.execute("INSERT INTO spaces(id,name,description) VALUES (?,?,?)", [
    Text(id),
    Text(display_name + "'s space"),
    Text("Your personal workspace."),
  ])
  |> ignore
  self.db.execute("INSERT INTO space_members(space_id,user_id) VALUES (?,?)", [
    Text(id),
    Text(user_id),
  ])
  |> ignore
  self.db.execute("INSERT INTO space_owners(space_id,user_id) VALUES (?,?)", [
    Text(id),
    Text(user_id),
  ])
  |> ignore
  self.db.execute(
    "INSERT INTO personal_spaces(user_id,space_id) VALUES (?,?)",
    [Text(user_id), Text(id)],
  )
  |> ignore
  id
}

///|
pub fn Store::finish_registration(
  self : Store,
  email : String,
  code : String,
) -> User? raise {
  let email = normalize_email(email)
  let code = code.trim().to_owned().to_lower()
  if !valid_account_code(code) {
    return None
  }
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  let rows = self.db.query(
    "SELECT * FROM account_challenges WHERE purpose='register' AND email=? AND token_hash=? AND used_at IS NULL AND expires_at>unixepoch()",
    [Text(email), Text(token_hash(code))],
  )
  guard rows is [row] else { return None }
  let username = row.text_by("username")
  if !self.db
    .query(
      "SELECT id FROM users WHERE username=? UNION ALL SELECT user_id FROM account_profiles WHERE email=?",
      [Text(username), Text(email)],
    )
    .is_empty() {
    raise AccountError::Conflict
  }
  let id = "user-" + random_hex(16)
  let name = row.text_by("display_name")
  self.db.execute(
    "INSERT INTO users(id,username,display_name,password_hash,main_space_id) VALUES (?,?,?,?,?)",
    [
      Text(id),
      Text(username),
      Text(name),
      Text(row.text_by("password_hash")),
      Text("personal-" + id),
    ],
  )
  |> ignore
  self.insert_personal_space(id, name) |> ignore
  self.db.execute(
    "INSERT INTO account_profiles(user_id,email,verified_at) VALUES (?,?,unixepoch())",
    [Text(id), Text(email)],
  )
  |> ignore
  self.consume_challenges(email, "register")
  let user = row_user(
    self.db.query("SELECT * FROM users WHERE id=?", [Text(id)])[0],
  )
  self.db.commit()
  committed = true
  Some(user)
}

///|
fn Store::consume_challenges(
  self : Store,
  email : String,
  purpose : String,
) -> Unit raise {
  self.db.execute(
    "UPDATE account_email_outbox SET body='',status=CASE WHEN status='pending' THEN 'cancelled' ELSE status END WHERE reference IN (SELECT id FROM account_challenges WHERE email=? AND purpose=?)",
    [Text(email), Text(purpose)],
  )
  |> ignore
  self.db.execute(
    "UPDATE account_challenges SET used_at=unixepoch(),password_hash='' WHERE email=? AND purpose=? AND used_at IS NULL",
    [Text(email), Text(purpose)],
  )
  |> ignore
}

///|
pub fn Store::request_password_reset(
  self : Store,
  email : String,
) -> Unit raise {
  let email = normalize_email(email)
  if !valid_email(email) {
    raise AccountError::Invalid("email")
  }
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  let rows = self.db.query(
    "SELECT user_id FROM account_profiles WHERE email=?",
    [Text(email)],
  )
  if rows is [row] && self.challenge_allowed(email, "reset") {
    let id = random_hex(16)
    let code = random_hex(16)
    self.db.execute(
      "INSERT INTO account_challenges(id,purpose,email,user_id,token_hash,expires_at) VALUES (?,'reset',?,?,?,unixepoch()+1800)",
      [
        Text(id),
        Text(email),
        Text(row.text_by("user_id")),
        Text(token_hash(code)),
      ],
    )
    |> ignore
    self.queue_account_email(
      email,
      "Reset your Ourdocs password",
      "Your Ourdocs reset code is: \{code}\n\nEnter your email, this code, and a new password on the Reset password page. This code expires in 30 minutes. If this was not you, ignore this message; your password is unchanged.",
      "reset",
      id,
    )
  }
  self.db.commit()
  committed = true
}

///|
pub fn Store::reset_password(
  self : Store,
  email : String,
  code : String,
  password : String,
) -> Bool raise {
  if !valid_password(password) {
    raise AccountError::Invalid("password")
  }
  let email = normalize_email(email)
  let code = code.trim().to_owned().to_lower()
  if !valid_account_code(code) {
    return false
  }
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  let rows = self.db.query(
    "SELECT r.user_id FROM account_challenges r JOIN account_profiles p ON p.user_id=r.user_id AND p.email=r.email WHERE r.purpose='reset' AND r.email=? AND r.token_hash=? AND r.used_at IS NULL AND r.expires_at>unixepoch()",
    [Text(email), Text(token_hash(code))],
  )
  guard rows is [row] else { return false }
  let user = row.text_by("user_id")
  self.db.execute("UPDATE users SET password_hash=? WHERE id=?", [
    Text(password_hash(password)),
    Text(user),
  ])
  |> ignore
  self.db.execute("DELETE FROM sessions WHERE user_id=?", [Text(user)])
  |> ignore
  self.consume_challenges(email, "reset")
  self.queue_account_email(
    email, "Your Ourdocs password was changed", "Your password was reset and all previous sessions were signed out. If this was not you, contact the site administrator immediately.",
    "password-changed", user,
  )
  self.db.commit()
  committed = true
  true
}

///|
pub fn Store::user_email(self : Store, user : User) -> String? raise {
  self.db
  .query("SELECT email FROM account_profiles WHERE user_id=?", [Text(user.id)])
  .get(0)
  .map(row => row.text(0))
}

///|
pub fn Store::create_account_session(self : Store, user : User) -> String raise {
  let token = random_hex(32)
  self.db.execute(
    "INSERT INTO sessions(token_hash,user_id,expires_at) VALUES (?,?,unixepoch()+604800)",
    [Text(token_hash(token)), Text(user.id)],
  )
  |> ignore
  token
}
