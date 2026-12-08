///|
#derive(ToJson)
pub(all) struct SpaceChoice {
  space : Space
  role : String
  personal : Bool
  icon : String
  color : String
}

///|
#derive(ToJson)
pub(all) struct SpaceMember {
  id : String
  username : String
  display_name : String
  role : String
}

///|
#derive(ToJson)
pub(all) struct SpaceInvitation {
  id : String
  email : String
  status : String
  expires_at : Int64
}

///|
/// Fixture identities can receive new IDs during a data reset. Resolve only
/// the known team's creator, retaining membership and main-space constraints.
fn Store::ensure_demo_space_owners(self : Store) -> Unit raise {
  self.db.execute(
    "INSERT INTO space_owners(space_id,user_id) SELECT m.space_id,u.id FROM space_members m JOIN users u ON u.id=m.user_id WHERE u.main_space_id=m.space_id AND ((m.space_id='product' AND u.username='alice') OR (m.space_id='engineering' AND u.username='bob')) ON CONFLICT DO NOTHING",
    [],
  )
  |> ignore
}

///|
/// Seed account IDs are stable across username changes.
fn User::may_join_space(self : User, space : String) -> Bool {
  ["product", "engineering"].contains(space) ||
  !["alice", "bob", "charlie"].contains(self.id)
}

///|
pub fn Store::owns_space(
  self : Store,
  user : User,
  space : String,
) -> Bool raise {
  !self.db
  .query(
    "SELECT 1 FROM space_owners o JOIN space_members m ON m.space_id=o.space_id AND m.user_id=o.user_id WHERE o.space_id=? AND o.user_id=?",
    [Text(space), Text(user.id)],
  )
  .is_empty()
}

///|
/// Existing demo landing spaces remain unchanged; every account also owns an
/// independent personal space. This is idempotent and never claims a team.
fn Store::ensure_personal_space(self : Store, user : User) -> Unit raise {
  if !self.db
    .query("SELECT 1 FROM personal_spaces WHERE user_id=?", [Text(user.id)])
    .is_empty() {
    return
  }
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  self.insert_personal_space(user.id, user.display_name) |> ignore
  self.db.commit()
  committed = true
}

///|
pub fn Store::spaces(self : Store, user : User) -> Array[SpaceChoice] raise {
  self.ensure_personal_space(user)
  self.db
  .query(
    "SELECT s.*,COALESCE(settings.icon,'') AS icon,COALESCE(settings.color,'auto') AS color,CASE WHEN o.user_id=? THEN 'owner' ELSE 'member' END AS role,CASE WHEN p.user_id=? THEN 1 ELSE 0 END AS personal FROM spaces s JOIN space_members m ON m.space_id=s.id LEFT JOIN space_owners o ON o.space_id=s.id LEFT JOIN personal_spaces p ON p.space_id=s.id LEFT JOIN space_settings settings ON settings.space_id=s.id LEFT JOIN space_order r ON r.space_id=s.id AND r.user_id=m.user_id WHERE m.user_id=? ORDER BY r.position IS NULL,r.position,personal DESC,s.name COLLATE NOCASE,s.id",
    [Text(user.id), Text(user.id), Text(user.id)],
  )
  .map(row => {
    space: {
      id: row.text_by("id"),
      name: row.text_by("name"),
      description: row.text_by("description"),
    },
    role: row.text_by("role"),
    personal: row.int_by("personal") == 1,
    icon: row.text_by("icon"),
    color: row.text_by("color"),
  })
}

///|
/// Ordering is a user preference. Validate the entire request before changing
/// it; newly joined spaces omitted by a concurrent client remain at the end.
pub fn Store::reorder_spaces(
  self : Store,
  user : User,
  order : Array[String],
) -> Unit raise {
  if order.is_empty() || order.length() > 128 {
    raise AccountError::Invalid("spaceOrder")
  }
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  let seen : Set[String] = Set([])
  for id in order {
    if seen.contains(id) || self.space(user, id) is None {
      raise AccountError::Invalid("spaceOrder")
    }
    seen.insert(id)
  }
  self.db.execute("DELETE FROM space_order WHERE user_id=?", [Text(user.id)])
  |> ignore
  for index, id in order {
    self.db.execute(
      "INSERT INTO space_order(user_id,space_id,position) VALUES (?,?,?)",
      [Text(user.id), Text(id), Int(index)],
    )
    |> ignore
  }
  self.db.commit()
  committed = true
}

///|
pub fn Store::create_space(
  self : Store,
  user : User,
  request_id : String,
  name : String,
  description : String,
) -> Space raise {
  let name = name.trim().to_owned()
  let description = description.trim().to_owned()
  if !valid_account_code(request_id) ||
    !valid_title(name) ||
    name.length() > 80 ||
    description.length() > 500 {
    raise AccountError::Invalid("space")
  }
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  let previous = self.db.query(
    "SELECT space_id FROM space_create_requests WHERE user_id=? AND request_id=?",
    [Text(user.id), Text(request_id)],
  )
  if previous is [row] {
    let space = self.space(user, row.text(0)).unwrap()
    self.db.commit()
    committed = true
    return space
  }
  let id = "space-" + random_hex(16)
  self.db.execute("INSERT INTO spaces(id,name,description) VALUES (?,?,?)", [
    Text(id),
    Text(name),
    Text(description),
  ])
  |> ignore
  self.db.execute("INSERT INTO space_members(space_id,user_id) VALUES (?,?)", [
    Text(id),
    Text(user.id),
  ])
  |> ignore
  self.db.execute("INSERT INTO space_owners(space_id,user_id) VALUES (?,?)", [
    Text(id),
    Text(user.id),
  ])
  |> ignore
  self.db.execute(
    "INSERT INTO space_create_requests(user_id,request_id,space_id) VALUES (?,?,?)",
    [Text(user.id), Text(request_id), Text(id)],
  )
  |> ignore
  self.db.commit()
  committed = true
  { id, name, description, }
}

///|
pub fn Store::space_members(
  self : Store,
  user : User,
  space : String,
) -> Array[SpaceMember] raise {
  if self.space(user, space) is None {
    raise AccountError::Missing
  }
  self.db
  .query(
    "SELECT u.id,u.username,u.display_name,CASE WHEN o.user_id=u.id THEN 'owner' ELSE 'member' END AS role FROM users u JOIN space_members m ON m.user_id=u.id LEFT JOIN space_owners o ON o.space_id=m.space_id WHERE m.space_id=? ORDER BY role DESC,u.display_name",
    [Text(space)],
  )
  .map(row => {
    id: row.text_by("id"),
    username: row.text_by("username"),
    display_name: row.text_by("display_name"),
    role: row.text_by("role"),
  })
}

///|
pub fn Store::space_invitations(
  self : Store,
  user : User,
  space : String,
) -> Array[SpaceInvitation] raise {
  if !self.owns_space(user, space) {
    raise AccountError::Forbidden
  }
  self.db
  .query(
    "SELECT id,email,CASE WHEN status='pending' AND expires_at<=unixepoch() THEN 'expired' ELSE status END AS status,expires_at FROM space_invitations WHERE space_id=? ORDER BY created_at DESC,id DESC LIMIT 100",
    [Text(space)],
  )
  .map(row => {
    id: row.text_by("id"),
    email: row.text_by("email"),
    status: row.text_by("status"),
    expires_at: row.int64_by("expires_at"),
  })
}

///|
pub fn Store::invite_to_space(
  self : Store,
  user : User,
  space : String,
  email : String,
  origin : String,
) -> Unit raise {
  let email = normalize_email(email)
  if !valid_email(email) {
    raise AccountError::Invalid("email")
  }
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  if !self.owns_space(user, space) {
    raise AccountError::Forbidden
  }
  if !self.account_limit("invite:" + user.id, 30, 3600) {
    raise AccountError::Limited
  }
  let name = self.space(user, space).unwrap().name
  if !self.db
    .query(
      "SELECT 1 FROM space_members m JOIN account_emails p ON p.user_id=m.user_id WHERE m.space_id=? AND p.email=?",
      [Text(space), Text(email)],
    )
    .is_empty() {
    raise AccountError::Conflict
  }
  if !self.db
    .query(
      "SELECT 1 FROM space_invitations WHERE space_id=? AND email=? AND status='pending' AND created_at>unixepoch()-60",
      [Text(space), Text(email)],
    )
    .is_empty() {
    raise AccountError::Limited
  }
  let id = random_hex(16)
  let code = random_hex(16)
  self.db.execute(
    "INSERT INTO space_invitations(id,space_id,inviter_id,email,token_hash,expires_at) VALUES (?,?,?,?,?,unixepoch()+604800)",
    [Text(id), Text(space), Text(user.id), Text(email), Text(token_hash(code))],
  )
  |> ignore
  self.queue_account_email(
    email,
    "Invitation to an Ourdocs space",
    "\{user.display_name} invited you to collaborate in \{name}.\n\nOpen \{origin}/invitations/\{code} and sign in with this email address to accept. New to Ourdocs? Create and verify your account first. This invitation expires in 7 days.",
    "invitation",
    id,
  )
  self.db.commit()
  committed = true
}

///|
pub fn Store::revoke_invitation(
  self : Store,
  user : User,
  space : String,
  id : String,
) -> Unit raise {
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  if !self.owns_space(user, space) {
    raise AccountError::Forbidden
  }
  self.db.execute(
    "UPDATE space_invitations SET status='revoked' WHERE id=? AND space_id=? AND status='pending'",
    [Text(id), Text(space)],
  )
  |> ignore
  self.db.execute(
    "UPDATE account_email_outbox SET body='',status='cancelled' WHERE purpose='invitation' AND reference IN (SELECT id FROM space_invitations WHERE id=? AND space_id=? AND status='revoked') AND status='pending'",
    [Text(id), Text(space)],
  )
  |> ignore
  self.db.commit()
  committed = true
}

///|
pub fn Store::invitation_space(
  self : Store,
  user : User,
  code : String,
) -> Space? raise {
  guard valid_account_code(code) else { return None }
  let rows = self.db.query(
    "SELECT s.* FROM space_invitations i JOIN spaces s ON s.id=i.space_id JOIN account_emails e ON e.email=i.email WHERE i.token_hash=? AND e.user_id=? AND i.status='pending' AND i.expires_at>unixepoch()",
    [Text(token_hash(code)), Text(user.id)],
  )
  guard rows is [row] else { return None }
  let id = row.text_by("id")
  guard user.may_join_space(id) else { return None }
  Some({
    id,
    name: row.text_by("name"),
    description: row.text_by("description"),
  })
}

///|
pub fn Store::accept_space_invitation(
  self : Store,
  user : User,
  code : String,
) -> Space? raise {
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  guard self.invitation_space(user, code) is Some(space) else { return None }
  self.db.execute(
    "INSERT INTO space_members(space_id,user_id) VALUES (?,?) ON CONFLICT(space_id,user_id) DO NOTHING",
    [Text(space.id), Text(user.id)],
  )
  |> ignore
  self.db.execute(
    "UPDATE space_invitations SET status='accepted',accepted_by=? WHERE token_hash=? AND status='pending'",
    [Text(user.id), Text(token_hash(code))],
  )
  |> ignore
  self.db.execute(
    "UPDATE account_email_outbox SET body='',status='cancelled' WHERE purpose='invitation' AND reference IN (SELECT id FROM space_invitations WHERE token_hash=?) AND status='pending'",
    [Text(token_hash(code))],
  )
  |> ignore
  self.db.commit()
  committed = true
  Some(space)
}
