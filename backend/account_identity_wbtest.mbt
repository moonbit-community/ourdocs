///|
test "one successful username change keeps identity and releases the old name" {
  let store = Store::open(":memory:")
  defer store.close()
  let user = test_account(store, "old-handle")
  let occupied = test_account(store, "occupied")
  let password = "ExamplePassword123!"
  let session = store.create_account_session(user)
  try store.change_username(user, "OLD-HANDLE", password) catch {
    AccountError::Invalid("usernameUnchanged") => ()
    error => raise error
  } noraise {
    _ => fail("An unchanged username was accepted")
  }
  try
    store.change_username(user, occupied.username.to_upper(), password)
  catch {
    AccountError::ConflictOn("usernameTaken") => ()
    error => raise error
  } noraise {
    _ => fail("An occupied username was accepted")
  }
  assert_true(store.account_settings(user).can_change_username)
  let changed = store.change_username(user, " New-Handle ", password)
  assert_eq(changed.id, user.id)
  assert_eq(changed.username, "new-handle")
  assert_eq(changed.main_space_id, user.main_space_id)
  assert_eq(changed.display_name, user.display_name)
  assert_eq(store.current_user(session).unwrap().username, "new-handle")
  assert_false(store.account_settings(user).can_change_username)
  assert_eq(store.change_username(user, "NEW-HANDLE", password).id, user.id)
  try store.change_username(user, "another-handle", password) catch {
    AccountError::ConflictOn("usernameAlreadyChanged") => ()
    error => raise error
  } noraise {
    _ => fail("A second change was accepted")
  }
  assert_true(store.login("old-handle", password) is None)
  assert_eq(store.login("NEW-HANDLE", password).unwrap().0.id, user.id)
  let address = "reclaimed@example.com"
  store.begin_registration("old-handle", "Another account", address, password)
  let reclaimed = store
    .finish_registration(address, test_account_code(store, "register", address))
    .unwrap()
  assert_not_eq(reclaimed.id, user.id)
  assert_eq(reclaimed.username, "old-handle")
}

///|
test "verified aliases work for login, recovery, and invitations until removed" {
  let store = Store::open(":memory:")
  defer store.close()
  let owner = test_account(store, "alias-owner")
  let user = test_account(store, "alias-user")
  let password = "ExamplePassword123!"
  let original = "alias-user@example.com"
  let secondary = "secondary@example.com"
  let third = "third@example.com"
  store.begin_email_binding(user, " SECONDARY@EXAMPLE.COM ", password)
  let code = test_account_code(store, "bind-email", secondary)
  assert_true(store.login(secondary, password) is None)
  try store.finish_email_binding(owner, secondary, code) catch {
    AccountError::Invalid("code") => ()
    error => raise error
  } noraise {
    _ => fail("A different account used the code")
  }
  let addresses = store.finish_email_binding(user, secondary, code.to_upper())
  assert_eq(addresses.length(), 2)
  assert_true(addresses[0].primary)
  assert_eq(addresses[0].address, original)
  assert_eq(
    store.login("SECONDARY@example.com", password).unwrap().0.id,
    user.id,
  )
  try
    store.begin_registration("signup", "Duplicate", secondary, password)
  catch {
    AccountError::Conflict => ()
    error => raise error
  } noraise {
    _ =>
      fail("Registration accepted an email already linked to another account")
  }
  store.invite_to_space(
    owner,
    owner.main_space_id,
    secondary,
    "https://ourdocs.example",
  )
  let invitation = store.db.query(
    "SELECT body FROM account_email_outbox WHERE purpose='invitation'",
    [],
  )[0].text(0)
  let start = invitation.find("/invitations/").unwrap() + 13
  let token = invitation[start:start + 32].to_owned()
  assert_eq(
    store.accept_space_invitation(user, token).unwrap().id,
    owner.main_space_id,
  )

  store.begin_email_binding(user, third, password)
  store.finish_email_binding(
    user,
    third,
    test_account_code(store, "bind-email", third),
  )
  |> ignore
  store.db.execute(
    "UPDATE account_emails SET verified_at=verified_at+1 WHERE email=?",
    [Text(third)],
  )
  |> ignore
  store.request_password_reset(original)
  store.request_password_reset(secondary)
  store.request_password_reset(third)
  let old_reset = test_account_code(store, "reset", original)
  let current_reset = test_account_code(store, "reset", secondary)
  let other_reset = test_account_code(store, "reset", third)
  let preserved_session = store.create_account_session(user)
  let next = store.remove_account_email(user, original, password)
  assert_eq(next.length(), 2)
  assert_true(next[0].primary)
  assert_eq(next[0].address, secondary)
  assert_true(store.current_user(preserved_session) is Some(_))
  assert_true(store.login(original, password) is None)
  assert_false(store.reset_password(original, old_reset, "NewTestPassword123!"))
  assert_eq(store.user_email(user), Some(secondary))
  assert_eq(store.space_members(owner, owner.main_space_id).length(), 2)

  let pending = "pending@example.com"
  store.begin_email_binding(user, pending, password)
  let pending_code = test_account_code(store, "bind-email", pending)
  assert_true(
    store.reset_password(secondary, current_reset, "NewTestPassword123!"),
  )
  assert_false(store.reset_password(third, other_reset, password))
  assert_true(store.current_user(preserved_session) is None)
  assert_true(store.login(third, "NewTestPassword123!") is Some(_))
  try store.finish_email_binding(user, pending, pending_code) catch {
    AccountError::Invalid("code") => ()
    error => raise error
  } noraise {
    _ => fail("A password reset did not invalidate a prior linking code")
  }
  let last = store.remove_account_email(user, third, "NewTestPassword123!")
  assert_eq(last.length(), 1)
  try store.remove_account_email(user, secondary, "NewTestPassword123!") catch {
    AccountError::ConflictOn("lastEmail") => ()
    error => raise error
  } noraise {
    _ => fail("A user lost their last verified email address")
  }
}

///|
test "backfill retains only verified legacy emails and never resurrects removed emails" {
  let db = @moonsqlite.SqliteDriver::open(":memory:")
  defer db.close()
  db.exec_script(schema)
  db.exec_script(accounts_schema)
  db.exec_script(
    (
      #|INSERT INTO users VALUES ('verified','verified','Verified','hash','space');
      #|INSERT INTO users VALUES ('pending','pending','Pending','hash','space');
      #|INSERT INTO account_profiles VALUES ('verified','Old@Example.com',123);
      #|INSERT INTO account_profiles VALUES ('pending','pending@example.com',0);
    ),
  )
  db.exec_script(account_emails_schema)
  db.exec_script(account_emails_schema)
  let entries = db.query("SELECT email,verified_at FROM account_emails", [])
  assert_eq(entries.length(), 1)
  assert_eq(entries[0].text(0), "Old@Example.com")
  assert_eq(entries[0].int(1), 123)
  db.exec_script(
    (
      #|INSERT INTO account_emails VALUES ('new@example.com','verified',124);
      #|UPDATE account_profiles SET email='new@example.com',verified_at=124 WHERE user_id='verified';
      #|DELETE FROM account_emails WHERE email='Old@Example.com';
    ),
  )
  db.exec_script(account_emails_schema)
  assert_eq(
    db.query("SELECT email FROM account_emails", [])[0].text(0),
    "new@example.com",
  )
  assert_eq(db.query("SELECT count(*) FROM account_emails", [])[0].int(0), 1)
}

///|
test "a legacy account can verify its first address and expired binding mail is cleared" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed()
  let password = "Ourdocs123!"
  let (user, _) = store.login("alice", password).unwrap()
  assert_true(store.account_emails(user).is_empty())
  store.begin_email_binding(user, "expired@example.com", password)
  let expired = test_account_code(store, "bind-email", "expired@example.com")
  store.db.execute(
    "UPDATE account_email_challenges SET expires_at=unixepoch()-1",
    [],
  )
  |> ignore
  try store.finish_email_binding(user, "expired@example.com", expired) catch {
    AccountError::Invalid("code") => ()
    error => raise error
  } noraise {
    _ => fail("An expired code linked an email")
  }
  assert_true(store.next_account_mail(origin="http://127.0.0.1") is None)
  let outbox = store.db.query(
      "SELECT status,body FROM account_email_outbox WHERE purpose='bind-email'",
      [],
    )[0]
  assert_eq(outbox.text(0), "cancelled")
  assert_eq(outbox.text(1), "")

  let primary = "first@example.com"
  store.begin_email_binding(user, primary, password)
  let code = test_account_code(store, "bind-email", primary)
  let addresses = store.finish_email_binding(user, primary, code)
  assert_eq(addresses.length(), 1)
  assert_eq(addresses[0].address, primary)
  assert_true(addresses[0].primary)
  assert_eq(store.user_email(user), Some(primary))
  assert_eq(store.login(primary, password).unwrap().0.id, user.id)
}
