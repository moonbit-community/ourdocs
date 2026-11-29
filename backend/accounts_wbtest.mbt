///|
fn test_account_code(
  store : Store,
  purpose : String,
  email : String,
) -> String raise {
  let body = store.db.query(
    "SELECT body FROM account_email_outbox WHERE purpose=? AND recipient=? ORDER BY created_at DESC,rowid DESC LIMIT 1",
    [Text(purpose), Text(email)],
  )[0].text(0)
  let start = body.find("code is: ").unwrap() + "code is: ".length()
  body[start:start + 32].to_owned()
}

///|
fn test_account(store : Store, username : String) -> User raise {
  let email = username + "@example.com"
  store.begin_registration(username, username, email, "ExamplePassword123!")
  store
  .finish_registration(email, test_account_code(store, "register", email))
  .unwrap()
}

///|
test "demo team ownership survives rotated account IDs without claiming other teams" {
  let store = Store::open(":memory:")
  defer store.close()
  store.db.begin()
  for space in ["product", "engineering", "unrelated"] {
    store.db.execute("INSERT INTO spaces VALUES (?,?,'')", [
      Text(space),
      Text(space),
    ])
    |> ignore
  }
  for
    (id, name, space) in [
      ("alice-reset-123", "alice", "product"),
      ("bob-reset-456", "bob", "engineering"),
      ("charlie-reset-789", "charlie", "product"),
    ] {
    store.db.execute("INSERT INTO users VALUES (?,?,?,'hash',?)", [
      Text(id),
      Text(name),
      Text(name),
      Text(space),
    ])
    |> ignore
    store.db.execute("INSERT INTO space_members VALUES (?,?)", [
      Text(space),
      Text(id),
    ])
    |> ignore
    store.db.execute("INSERT INTO space_members VALUES ('unrelated',?)", [
      Text(id),
    ])
    |> ignore
  }
  store.db.commit()
  store.ensure_demo_space_owners()
  store.ensure_demo_space_owners()
  let rows = store.db.query(
    "SELECT space_id,user_id FROM space_owners ORDER BY space_id",
    [],
  )
  assert_eq(rows.length(), 2)
  assert_eq(rows[0].text(1), "bob-reset-456")
  assert_eq(rows[1].text(1), "alice-reset-123")
  store.db.execute(
    "UPDATE space_owners SET user_id='charlie-reset-789' WHERE space_id='product'",
    [],
  )
  |> ignore
  store.ensure_demo_space_owners()
  assert_eq(
    store.db.query(
      "SELECT user_id FROM space_owners WHERE space_id='product'",
      [],
    )[0].text(0),
    "charlie-reset-789",
  )
  assert_true(store.db.query("PRAGMA foreign_key_check", []).is_empty())
}

///|
test "registration verifies email and creates an isolated owned personal space atomically" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed()
  store.begin_registration(
    "new-person", "新的用户", " PERSON@EXAMPLE.COM ", "ExamplePassword123!",
  )
  assert_eq(store.db.query("SELECT count(*) FROM users", [])[0].int(0), 3)
  assert_true(store.login("person@example.com", "ExamplePassword123!") is None)
  assert_true(
    store.finish_registration("person@example.com", "invalid") is None,
  )
  let code = test_account_code(store, "register", "person@example.com")
  assert_true(
    store.db.query("SELECT token_hash FROM account_challenges", [])[0].text(0) !=
    code,
  )
  let user = store
    .finish_registration("person@example.com", code.to_upper())
    .unwrap()
  assert_eq(user.username, "new-person")
  assert_eq(user.display_name, "新的用户")
  let spaces = store.spaces(user)
  assert_eq(spaces.length(), 1)
  assert_true(spaces[0].personal)
  assert_eq(spaces[0].role, "owner")
  assert_eq(spaces[0].space.id, user.main_space_id)
  assert_true(store.owns_space(user, user.main_space_id))
  assert_true(store.space(user, "product") is None)
  assert_true(store.finish_registration("person@example.com", code) is None)
  let (login, token) = store
    .login("PERSON@EXAMPLE.COM", "ExamplePassword123!")
    .unwrap()
  assert_eq(login.id, user.id)
  assert_eq(store.current_user(token).unwrap().id, user.id)
  assert_eq(store.user_email(user), Some("person@example.com"))
  assert_true(store.db.query("PRAGMA foreign_key_check", []).is_empty())
  assert_eq(store.db.query("PRAGMA user_version", [])[0].int(0), 2)
}

///|
test "reset codes expire are single use and revoke only the recovered account sessions" {
  let store = Store::open(":memory:")
  defer store.close()
  let alice = test_account(store, "person-one")
  let bob = test_account(store, "person-two")
  let alice_token = store.create_account_session(alice)
  let another = store.create_account_session(alice)
  let bob_token = store.create_account_session(bob)
  store.request_password_reset("missing@example.com")
  assert_eq(
    store.db.query(
      "SELECT count(*) FROM account_challenges WHERE purpose='reset'",
      [],
    )[0].int(0),
    0,
  )
  store.request_password_reset("PERSON-ONE@example.com")
  let code = test_account_code(store, "reset", "person-one@example.com")
  store.request_password_reset("person-one@example.com")
  assert_eq(
    store.db.query(
      "SELECT count(*) FROM account_challenges WHERE purpose='reset'",
      [],
    )[0].int(0),
    1,
  )
  assert_false(
    store.reset_password(
      "person-two@example.com", code, "DifferentPassword123!",
    ),
  )
  assert_true(
    store.reset_password(
      "person-one@example.com", code, "DifferentPassword123!",
    ),
  )
  assert_false(
    store.reset_password("person-one@example.com", code, "ThirdPassword123!"),
  )
  assert_true(store.current_user(alice_token) is None)
  assert_true(store.current_user(another) is None)
  assert_true(store.current_user(bob_token) is Some(_))
  assert_true(store.login(alice.username, "ExamplePassword123!") is None)
  assert_true(store.login(alice.username, "DifferentPassword123!") is Some(_))
  assert_true(
    store.db
    .query("SELECT body FROM account_email_outbox WHERE purpose='reset'", [])
    .all(row => row.text(0).is_empty()),
  )
}

///|
test "space creation retries are idempotent and invitations bind verified email and ownership" {
  let store = Store::open(":memory:")
  defer store.close()
  let owner = test_account(store, "owner-user")
  let invited = test_account(store, "invited-user")
  let outsider = test_account(store, "outside-user")
  let space = store.create_space(
    owner,
    "a".repeat(32),
    "Team",
    "A shared project",
  )
  assert_eq(
    store.create_space(owner, "a".repeat(32), "Team", "A shared project").id,
    space.id,
  )
  assert_eq(store.spaces(owner).length(), 2)
  assert_true(store.space(invited, space.id) is None)
  try
    store.invite_to_space(
      outsider,
      space.id,
      "invited-user@example.com",
      "https://ourdocs.example",
    )
  catch {
    AccountError::Forbidden => ()
    error => raise error
  } noraise {
    _ => fail("An outsider invited a collaborator")
  }
  store.invite_to_space(
    owner,
    space.id,
    "invited-user@example.com",
    "https://ourdocs.example",
  )
  let body = store.db.query(
    "SELECT body FROM account_email_outbox WHERE purpose='invitation'",
    [],
  )[0].text(0)
  let at = body.find("/invitations/").unwrap() + 13
  let code = body[at:at + 32].to_owned()
  assert_true(store.invitation_space(outsider, code) is None)
  assert_true(store.accept_space_invitation(outsider, code) is None)
  assert_eq(store.invitation_space(invited, code).unwrap().id, space.id)
  assert_eq(store.accept_space_invitation(invited, code).unwrap().id, space.id)
  assert_eq(store.spaces(invited).length(), 2)
  assert_false(store.owns_space(invited, space.id))
  assert_true(store.accept_space_invitation(invited, code) is None)
  assert_eq(store.space_members(owner, space.id).length(), 2)
  assert_eq(store.space_invitations(owner, space.id)[0].status, "accepted")
  assert_true(store.db.query("PRAGMA foreign_key_check", []).is_empty())
}

///|
test "demo accounts keep passwords and landing spaces while gaining separate personal spaces" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed()
  for
    (name, landing) in [
      ("alice", "product"),
      ("bob", "engineering"),
      ("charlie", "product"),
    ] {
    let (user, _) = store.login(name, "Ourdocs123!").unwrap()
    assert_eq(user.main_space_id, landing)
    let spaces = store.spaces(user)
    assert_eq(spaces.length(), 2)
    assert_true(spaces[0].personal)
    assert_eq(spaces[0].role, "owner")
    assert_false(spaces[1].personal)
  }
  store.seed()
  assert_eq(store.db.query("SELECT count(*) FROM users", [])[0].int(0), 3)
}

///|
test "account validation and request limits reject unsafe or oversized values" {
  assert_true(valid_email("person+tag@example.com"))
  for
    email in [
      "bad", "@example.com", "a@b", "a..b@example.com", "a@-example.com", "x\n@example.com",
      "a@b..com",
    ] {
    assert_false(valid_email(email))
  }
  assert_true(valid_password("Password123!"))
  assert_false(valid_password("short"))
  assert_false(valid_password("Password\u0000ignored"))
  assert_false(valid_password("密".repeat(25)))
  let store = Store::open(":memory:")
  defer store.close()
  assert_true(store.account_limit("request", 2, 60))
  assert_true(store.account_limit("request", 2, 60))
  assert_false(store.account_limit("request", 2, 60))
}

///|
test "expired verification and reset codes cannot activate or change an account" {
  let store = Store::open(":memory:")
  defer store.close()
  store.begin_registration(
    "expire-user", "Expire", "expire@example.com", "PasswordForTesting123!",
  )
  let code = test_account_code(store, "register", "expire@example.com")
  store.db.execute("UPDATE account_challenges SET expires_at=unixepoch()-1", [])
  |> ignore
  assert_true(store.finish_registration("expire@example.com", code) is None)
  assert_eq(store.db.query("SELECT count(*) FROM users", [])[0].int(0), 0)
  let user = test_account(store, "reset-expire")
  store.request_password_reset("reset-expire@example.com")
  let reset = test_account_code(store, "reset", "reset-expire@example.com")
  store.db.execute(
    "UPDATE account_challenges SET expires_at=unixepoch()-1 WHERE purpose='reset'",
    [],
  )
  |> ignore
  assert_false(
    store.reset_password(
      "reset-expire@example.com", reset, "AnotherPassword123!",
    ),
  )
  assert_true(store.login(user.username, "ExamplePassword123!") is Some(_))
}

///|
test "revoked and expired invitations cannot grant space membership" {
  let store = Store::open(":memory:")
  defer store.close()
  let owner = test_account(store, "inv-owner")
  let guest = test_account(store, "inv-guest")
  let space = store.create_space(owner, "b".repeat(32), "Private", "")
  store.invite_to_space(
    owner,
    space.id,
    "inv-guest@example.com",
    "https://ourdocs.example",
  )
  let body = store.db.query(
    "SELECT body FROM account_email_outbox WHERE purpose='invitation'",
    [],
  )[0].text(0)
  let at = body.find("/invitations/").unwrap() + 13
  let code = body[at:at + 32].to_owned()
  let unrelated = store.create_space(owner, "c".repeat(32), "Other project", "")
  store.revoke_invitation(
    owner,
    unrelated.id,
    store.space_invitations(owner, space.id)[0].id,
  )
  assert_true(store.invitation_space(guest, code) is Some(_))
  assert_eq(
    store.db.query(
      "SELECT status FROM account_email_outbox WHERE purpose='invitation'",
      [],
    )[0].text(0),
    "pending",
  )
  store.db.execute(
    "UPDATE space_invitations SET expires_at=unixepoch()-1 WHERE space_id=?",
    [Text(space.id)],
  )
  |> ignore
  assert_true(store.accept_space_invitation(guest, code) is None)
  assert_true(store.space(guest, space.id) is None)
  assert_eq(store.space_invitations(owner, space.id)[0].status, "expired")
  store.db.execute(
    "UPDATE space_invitations SET expires_at=unixepoch()+60 WHERE space_id=?",
    [Text(space.id)],
  )
  |> ignore
  store.revoke_invitation(
    owner,
    space.id,
    store.space_invitations(owner, space.id)[0].id,
  )
  assert_true(store.accept_space_invitation(guest, code) is None)
  assert_true(store.space(guest, space.id) is None)
  assert_eq(
    store.db.query(
      "SELECT body FROM account_email_outbox WHERE purpose='invitation'",
      [],
    )[0].text(0),
    "",
  )
}

///|
test "mail worker drops expired codes and clears delivered secrets" {
  let origin = "https://docs.example.test"
  let store = Store::open(":memory:")
  defer store.close()
  store.begin_registration(
    "mail-user", "Mail", "mail@example.com", "PasswordForTesting123!",
  )
  let message = store.next_account_mail(origin~).unwrap()
  assert_true(message.body.contains("code is: "))
  store.complete_account_mail(message.id, true)
  assert_eq(
    store.db.query("SELECT body FROM account_email_outbox WHERE id=?", [
      Text(message.id),
    ])[0].text(0),
    "",
  )
  assert_true(store.next_account_mail(origin~) is None)
  store.begin_registration(
    "expired-mail", "Mail", "expired@example.com", "PasswordForTesting123!",
  )
  store.db.execute("UPDATE account_challenges SET expires_at=unixepoch()-1", [])
  |> ignore
  assert_true(store.next_account_mail(origin~) is None)
  assert_eq(
    store.db.query(
      "SELECT status FROM account_email_outbox WHERE recipient='expired@example.com'",
      [],
    )[0].text(0),
    "cancelled",
  )
}

///|
test "demo accounts cannot claim invitations to ordinary spaces" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let (bob, _) = store.login("bob", "Ourdocs123!").unwrap()
  let owner = test_account(store, "ordinary-owner")
  let guest = test_account(store, "ordinary-member")
  let alice_personal = store
    .spaces(alice)
    .iter()
    .find_first(space => space.personal)
    .unwrap().space.id
  store.db.execute(
    "INSERT INTO account_emails VALUES ('demo@example.com', 'bob', 1)",
    [],
  )
  |> ignore
  for
    (inviter, space, code, allowed) in [
      (owner, owner.main_space_id, "a".repeat(32), false),
      (alice, alice_personal, "b".repeat(32), false),
      (alice, "product", "c".repeat(32), true),
    ] {
    store.db.execute(
      "INSERT INTO space_invitations(id,space_id,inviter_id,email,token_hash,expires_at) VALUES (?,?,?,'demo@example.com',?,unixepoch()+60)",
      [Text(code), Text(space), Text(inviter.id), Text(token_hash(code))],
    )
    |> ignore
    assert_eq(store.invitation_space(bob, code) is Some(_), allowed)
    assert_eq(store.accept_space_invitation(bob, code) is Some(_), allowed)
    assert_eq(store.space(bob, space) is Some(_), allowed)
  }

  guard store.create_document(
      owner,
      owner.main_space_id,
      "d".repeat(32),
      "Shared document",
    )
    is Created(doc) else {
    fail("Expected a new document")
  }
  guard store.create_document_share(owner, doc.id, "space_member")
    is { "token": String(token), .. } else {
    fail("Expected a space invitation link")
  }
  assert_eq(
    store.claim_document_space_share(bob, token, false),
    Some({ "id": Json(doc.id) }),
  )
  let denied = Ok(store.claim_document_space_share(bob, token, true)) catch {
    error => Err(error)
  }
  assert_true(denied is Err(AccountError::Forbidden))
  assert_true(store.space(bob, owner.main_space_id) is None)
  assert_true(store.claim_document_space_share(guest, token, true) is Some(_))
  assert_true(store.space(guest, owner.main_space_id) is Some(_))
}
