///|
test "personal settings persist independently and reject invalid values atomically" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, token) = store.login("alice", "Ourdocs123!").unwrap()
  let (bob, _) = store.login("bob", "Ourdocs123!").unwrap()
  let saved = store.save_account_settings(
    alice, "Alice Notes", "zh", "Asia/Shanghai", "dark", "A place for ideas.",
  )
  assert_eq(saved.display_name, "Alice Notes")
  assert_eq(store.current_user(token).unwrap().display_name, "Alice Notes")
  assert_eq(store.account_settings(alice).timezone, "Asia/Shanghai")
  assert_eq(store.account_settings(bob).appearance, "system")
  for
    (language, timezone, appearance) in [
      ("de", "UTC", "light"),
      ("en", "../etc/passwd", "light"),
      ("en", "UTC", "invalid"),
    ] {
    try
      store.save_account_settings(
        alice, "Changed", language, timezone, appearance, "",
      )
    catch {
      AccountError::Invalid(_) => ()
      error => raise error
    } noraise {
      _ => fail("Invalid settings were saved")
    }
    assert_eq(store.account_settings(alice).display_name, "Alice Notes")
  }
}

///|
test "password change checks the current password and preserves only the current session" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed()
  let (user, current) = store.login("alice", "Ourdocs123!").unwrap()
  let (_, other) = store.login("alice", "Ourdocs123!").unwrap()
  try
    store.change_password(user, "wrong", "ChangedPassword123!", current)
  catch {
    AccountError::Invalid(_) => ()
    error => raise error
  } noraise {
    _ => fail("Wrong current password accepted")
  }
  assert_true(store.current_user(other) is Some(_))
  store.change_password(user, "Ourdocs123!", "ChangedPassword123!", current)
  assert_true(store.current_user(current) is Some(_))
  assert_true(store.current_user(other) is None)
  assert_true(store.login("alice", "Ourdocs123!") is None)
  assert_true(store.login("alice", "ChangedPassword123!") is Some(_))
}

///|
test "space settings enforce ownership and removing a member preserves their personal space" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let (charlie, token) = store.login("charlie", "Ourdocs123!").unwrap()
  let changed = store.update_space_settings(
    alice, "product", "Team handbook", "Decisions and notes", "📚", "green",
  )
  assert_eq(changed.space.name, "Team handbook")
  assert_eq(
    store
    .spaces(alice)
    .iter()
    .find_first(choice => choice.space.id == "product")
    .unwrap().icon,
    "📚",
  )
  try
    store.update_space_settings(
      charlie, "product", "Not allowed", "", "", "auto",
    )
  catch {
    AccountError::Forbidden => ()
    error => raise error
  } noraise {
    _ => fail("Member edited space settings")
  }
  try store.leave_space(alice, "product") catch {
    AccountError::Invalid(_) => ()
    error => raise error
  } noraise {
    _ => fail("Owner left space")
  }
  store.remove_space_member(alice, "product", charlie.id)
  assert_true(store.space(charlie, "product") is None)
  assert_true(store.document_metadata(charlie, "welcome") is None)
  let user = store.current_user(token).unwrap()
  assert_true(user.main_space_id != "product")
  assert_true(store.space(user, user.main_space_id) is Some(_))
  assert_true(store.db.query("PRAGMA foreign_key_check", []).is_empty())
}

///|
test "quick preference patches preserve profile data and other preferences" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (user, _) = store.login("alice", "Ourdocs123!").unwrap()
  store.save_account_settings(
    user, "Author", "en", "Asia/Shanghai", "system", "Profile bio",
  )
  |> ignore
  store.patch_preference(user, "appearance", "dark") |> ignore
  let settings = store.patch_preference(user, "language", "zh")
  assert_eq(settings.display_name, "Author")
  assert_eq(settings.timezone, "Asia/Shanghai")
  assert_eq(settings.bio, "Profile bio")
  assert_eq(settings.appearance, "dark")
  assert_eq(settings.language, "zh")
  try store.patch_preference(user, "display_name", "Changed") catch {
    AccountError::Invalid(_) => ()
    error => raise error
  } noraise {
    _ => fail("Unexpected preference field accepted")
  }
}
