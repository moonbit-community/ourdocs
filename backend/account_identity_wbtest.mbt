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
