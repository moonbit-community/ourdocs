///|
let account_username_schema : String =
  #|CREATE TABLE IF NOT EXISTS account_username_changes (
  #| user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE
  #|);

///|
fn Store::username_taken(self : Store, username : String) -> Bool raise {
  !self.db
  .query("SELECT 1 FROM users WHERE username=?", [Text(username)])
  .is_empty()
}

///|
pub fn Store::change_username(
  self : Store,
  user : User,
  requested : String,
  current_password : String,
) -> User raise {
  let username = requested.trim().to_owned().to_lower()
  guard valid_username(username) else {
    raise AccountError::Invalid("username")
  }
  self.begin_account_write()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  self.verify_current_password(user, current_password)
  let row = self.db.query(
      "SELECT u.*,EXISTS(SELECT 1 FROM account_username_changes c WHERE c.user_id=u.id) AS changed FROM users u WHERE u.id=?",
      [Text(user.id)],
    )[0]
  let current = row_user(row)
  if row.int_by("changed") == 1 {
    // A client can retry the same change if the response was lost.
    if current.username.to_lower() == username {
      return current
    }
    raise AccountError::ConflictOn("usernameAlreadyChanged")
  }
  guard current.username.to_lower() != username else {
    raise AccountError::Invalid("usernameUnchanged")
  }
  guard !self.username_taken(username) else {
    raise AccountError::ConflictOn("usernameTaken")
  }
  self.db.execute("INSERT INTO account_username_changes(user_id) VALUES (?)", [
    Text(user.id),
  ])
  |> ignore
  self.db.execute("UPDATE users SET username=? WHERE id=?", [
    Text(username),
    Text(user.id),
  ])
  |> ignore
  self.db.commit()
  committed = true
  { ..current, username, }
}
