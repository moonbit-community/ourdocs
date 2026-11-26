///|
#derive(ToJson)
pub(all) struct AccountSettings {
  display_name : String
  username : String
  can_change_username : Bool
  email : String
  language : String
  timezone : String
  appearance : String
  bio : String
  avatar_version : String
  email_missed_mentions : Bool
}

///|
pub fn valid_timezone(value : String) -> Bool {
  value == "system" ||
  value == "UTC" ||
  (
    value.length() <= 64 &&
    value.contains("/") &&
    value
    .split("/")
    .all(part => {
      !part.is_empty() &&
      part != "." &&
      part != ".." &&
      part
      .iter()
      .all(ch => {
        ch.is_ascii_alphabetic() ||
        ch.is_ascii_digit() ||
        ch == '_' ||
        ch == '-' ||
        ch == '+'
      })
    })
  )
}

///|
pub fn Store::account_settings(
  self : Store,
  user : User,
) -> AccountSettings raise {
  let rows = self.db.query(
    "SELECT u.display_name,u.username,NOT EXISTS(SELECT 1 FROM account_username_changes c WHERE c.user_id=u.id) AS can_change_username,COALESCE(p.email,'') AS email,COALESCE(s.language,'en') AS language,COALESCE(s.timezone,'system') AS timezone,COALESCE(s.appearance,'system') AS appearance,COALESCE(s.bio,'') AS bio,COALESCE(a.version,'') AS avatar_version, EXISTS(SELECT 1 FROM mention_email_preferences m WHERE m.user_id=u.id AND p.verified_at>0) AS email_missed_mentions FROM users u LEFT JOIN account_profiles p ON p.user_id=u.id LEFT JOIN user_settings s ON s.user_id=u.id LEFT JOIN user_avatars a ON a.user_id=u.id WHERE u.id=?",
    [Text(user.id)],
  )
  guard rows is [row] else { raise AccountError::Missing }
  {
    display_name: row.text_by("display_name"),
    username: row.text_by("username"),
    can_change_username: row.int_by("can_change_username") == 1,
    email: row.text_by("email"),
    language: row.text_by("language"),
    timezone: row.text_by("timezone"),
    appearance: row.text_by("appearance"),
    bio: row.text_by("bio"),
    avatar_version: row.text_by("avatar_version"),
    email_missed_mentions: row.int_by("email_missed_mentions") == 1,
  }
}

///|
pub fn Store::save_account_settings(
  self : Store,
  user : User,
  name : String,
  language : String,
  timezone : String,
  appearance : String,
  bio : String,
  email_missed_mentions? : Bool,
) -> AccountSettings raise {
  let name = name.trim().to_owned()
  if !valid_title(name) ||
    name.length() > 80 ||
    bio.length() > 300 ||
    !["en", "zh"].contains(language) ||
    !["system", "light", "dark"].contains(appearance) ||
    !valid_timezone(timezone) {
    raise AccountError::Invalid("settings")
  }
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  self.db.execute("UPDATE users SET display_name=? WHERE id=?", [
    Text(name),
    Text(user.id),
  ])
  |> ignore
  self.db.execute(
    "INSERT INTO user_settings(user_id,language,timezone,appearance,bio) VALUES (?,?,?,?,?) ON CONFLICT(user_id) DO UPDATE SET language=excluded.language,timezone=excluded.timezone,appearance=excluded.appearance,bio=excluded.bio",
    [Text(user.id), Text(language), Text(timezone), Text(appearance), Text(bio)],
  )
  |> ignore
  if email_missed_mentions is Some(enabled) {
    if enabled {
      guard !self.db
        .query(
          "SELECT 1 FROM account_profiles WHERE user_id=? AND verified_at>0",
          [Text(user.id)],
        )
        .is_empty() else {
        raise AccountError::Invalid("settings")
      }
      self.db.execute(
        "INSERT INTO mention_email_preferences(user_id) VALUES (?) ON CONFLICT(user_id) DO NOTHING",
        [Text(user.id)],
      )
      |> ignore
    } else {
      self.db.execute("DELETE FROM mention_email_preferences WHERE user_id=?", [
        Text(user.id),
      ])
      |> ignore
    }
  }
  let settings = self.account_settings(user)
  self.db.commit()
  committed = true
  settings
}

///|
pub fn Store::save_avatar(
  self : Store,
  user : User,
  content : Bytes,
) -> AccountSettings raise {
  if content.length() <= 24 ||
    content.length() > 1048576 ||
    content[:8] != b"\x89PNG\r\n\x1a\n"[:] {
    raise AccountError::Invalid("avatar")
  }
  self.db.execute(
    "INSERT INTO user_avatars(user_id,version,content) VALUES (?,?,?) ON CONFLICT(user_id) DO UPDATE SET version=excluded.version,content=excluded.content",
    [Text(user.id), Text(random_hex(16)), Blob(content)],
  )
  |> ignore
  self.account_settings(user)
}

///|
pub fn Store::remove_avatar(self : Store, user : User) -> AccountSettings raise {
  self.db.execute("DELETE FROM user_avatars WHERE user_id=?", [Text(user.id)])
  |> ignore
  self.account_settings(user)
}

///|
pub fn Store::avatar(self : Store, user : User, id : String) -> Bytes? raise {
  let rows = self.db.query(
    "SELECT a.content FROM user_avatars a WHERE a.user_id=? AND (a.user_id=? OR EXISTS(SELECT 1 FROM space_members mine JOIN space_members theirs ON theirs.space_id=mine.space_id WHERE mine.user_id=? AND theirs.user_id=a.user_id))",
    [Text(id), Text(user.id), Text(user.id)],
  )
  rows.get(0).map(row => row.blob(0))
}

///|
pub fn Store::revoke_other_sessions(
  self : Store,
  user : User,
  token : String,
) -> Unit raise {
  self.db.execute("DELETE FROM sessions WHERE user_id=? AND token_hash<>?", [
    Text(user.id),
    Text(token_hash(token)),
  ])
  |> ignore
}

///|
pub fn Store::session_count(self : Store, user : User) -> Int32 raise {
  self.db.query(
    "SELECT count(*) FROM sessions WHERE user_id=? AND expires_at>unixepoch()",
    [Text(user.id)],
  )[0].int(0)
}

///|
pub fn Store::change_password(
  self : Store,
  user : User,
  current : String,
  password : String,
  token : String,
) -> Unit raise {
  if !valid_password(password) {
    raise AccountError::Invalid("password")
  }
  guard current.length() <= 100 && @utf8.encode(current).length() <= 72 else {
    raise AccountError::Invalid("currentPassword")
  }
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  let rows = self.db.query("SELECT password_hash FROM users WHERE id=?", [
    Text(user.id),
  ])
  guard rows is [row] &&
    @bcrypt.verify(password=@utf8.encode(current), hashed=row.text(0)) else {
    raise AccountError::Invalid("currentPassword")
  }
  self.db.execute("UPDATE users SET password_hash=? WHERE id=?", [
    Text(password_hash(password)),
    Text(user.id),
  ])
  |> ignore
  self.revoke_other_sessions(user, token)
  if self.user_email(user) is Some(email) {
    self.consume_challenges(email, "reset")
    self.queue_account_email(
      email,
      "Your Ourdocs password was changed",
      "Your password was changed from account settings. Other sessions have been signed out. If this was not you, reset your password immediately.",
      "password-changed",
      user.id,
    )
  }
  self.db.commit()
  committed = true
}

///|
#derive(ToJson)
pub(all) struct SpaceSettings {
  space : Space
  icon : String
  color : String
  owner_id : String
  can_manage : Bool
  personal : Bool
}

///|
pub fn Store::space_settings(
  self : Store,
  user : User,
  id : String,
) -> SpaceSettings raise {
  guard self.space(user, id) is Some(space) else { raise AccountError::Missing }
  let row = self.db.query(
      "SELECT COALESCE(s.icon,'') AS icon,COALESCE(s.color,'auto') AS color,COALESCE(o.user_id,'') AS owner_id,EXISTS(SELECT 1 FROM personal_spaces p WHERE p.space_id=?) AS personal FROM spaces base LEFT JOIN space_settings s ON s.space_id=base.id LEFT JOIN space_owners o ON o.space_id=base.id WHERE base.id=?",
      [Text(id), Text(id)],
    )[0]
  {
    space,
    icon: row.text_by("icon"),
    color: row.text_by("color"),
    owner_id: row.text_by("owner_id"),
    can_manage: self.owns_space(user, id),
    personal: row.int_by("personal") == 1,
  }
}

///|
pub fn Store::update_space_settings(
  self : Store,
  user : User,
  id : String,
  name : String,
  description : String,
  icon : String,
  color : String,
) -> SpaceSettings raise {
  let name = name.trim().to_owned()
  if !valid_title(name) ||
    name.length() > 80 ||
    description.length() > 500 ||
    !["", "📚", "🌱", "💡", "🎨", "🚀", "🏠", "📝", "🧩"].contains(
      icon,
    ) ||
    !["auto", "blue", "green", "amber", "rose", "violet", "teal"].contains(
      color,
    ) {
    raise AccountError::Invalid("space")
  }
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  if !self.owns_space(user, id) {
    raise AccountError::Forbidden
  }
  self.db.execute("UPDATE spaces SET name=?,description=? WHERE id=?", [
    Text(name),
    Text(description),
    Text(id),
  ])
  |> ignore
  self.db.execute(
    "INSERT INTO space_settings(space_id,icon,color) VALUES (?,?,?) ON CONFLICT(space_id) DO UPDATE SET icon=excluded.icon,color=excluded.color",
    [Text(id), Text(icon), Text(color)],
  )
  |> ignore
  let result = self.space_settings(user, id)
  self.db.commit()
  committed = true
  result
}

///|
pub fn Store::remove_space_member(
  self : Store,
  user : User,
  space : String,
  member_id : String,
) -> Unit raise {
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  if !self.owns_space(user, space) {
    raise AccountError::Forbidden
  }
  if member_id == user.id {
    raise AccountError::Invalid("owner")
  }
  let rows = self.db.query("SELECT main_space_id FROM users WHERE id=?", [
    Text(member_id),
  ])
  if rows is [row] && row.text(0) == space {
    let name = self.db.query("SELECT display_name FROM users WHERE id=?", [
      Text(member_id),
    ])[0].text(0)
    self.ensure_personal_space_in_transaction(member_id, name)
    self.db.execute(
      "UPDATE users SET main_space_id=(SELECT space_id FROM personal_spaces WHERE user_id=?) WHERE id=?",
      [Text(member_id), Text(member_id)],
    )
    |> ignore
  }
  self.db.execute("DELETE FROM space_members WHERE space_id=? AND user_id=?", [
    Text(space),
    Text(member_id),
  ])
  |> ignore
  self.db.commit()
  committed = true
}

///|
fn Store::ensure_personal_space_in_transaction(
  self : Store,
  id : String,
  name : String,
) -> Unit raise {
  if self.db
    .query("SELECT 1 FROM personal_spaces WHERE user_id=?", [Text(id)])
    .is_empty() {
    self.insert_personal_space(id, name) |> ignore
  }
}

///|
pub fn Store::leave_space(
  self : Store,
  user : User,
  space : String,
) -> Unit raise {
  if self.owns_space(user, space) {
    raise AccountError::Invalid("owner")
  }
  guard self.space(user, space) is Some(_) else { raise AccountError::Missing }
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  self.ensure_personal_space_in_transaction(user.id, user.display_name)
  self.db.execute(
    "UPDATE users SET main_space_id=(SELECT space_id FROM personal_spaces WHERE user_id=?) WHERE id=? AND main_space_id=?",
    [Text(user.id), Text(user.id), Text(space)],
  )
  |> ignore
  self.db.execute("DELETE FROM space_members WHERE space_id=? AND user_id=?", [
    Text(space),
    Text(user.id),
  ])
  |> ignore
  self.db.commit()
  committed = true
}

///|
pub extend AccountSettings with ToJson::{to_json}

///|
pub extend SpaceSettings with ToJson::{to_json}

///|
/// Patch only the selected preference so quick controls do not overwrite a
/// profile form or preferences saved by another device.
pub fn Store::patch_preference(
  self : Store,
  user : User,
  field : String,
  value : String,
) -> AccountSettings raise {
  if (field == "language" && !["en", "zh"].contains(value)) ||
    (field == "appearance" && !["system", "light", "dark"].contains(value)) ||
    !["language", "appearance"].contains(field) {
    raise AccountError::Invalid("settings")
  }
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  self.db.execute("INSERT OR IGNORE INTO user_settings(user_id) VALUES (?)", [
    Text(user.id),
  ])
  |> ignore
  if field == "language" {
    self.db.execute("UPDATE user_settings SET language=? WHERE user_id=?", [
      Text(value),
      Text(user.id),
    ])
    |> ignore
  } else {
    self.db.execute("UPDATE user_settings SET appearance=? WHERE user_id=?", [
      Text(value),
      Text(user.id),
    ])
    |> ignore
  }
  let settings = self.account_settings(user)
  self.db.commit()
  committed = true
  settings
}
