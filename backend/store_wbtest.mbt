///|
test "seed is idempotent and shared spaces enforce membership" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed()
  let original_hash = store.db.query(
    "SELECT password_hash FROM users WHERE id = 'alice'",
    [],
  )[0].text(0)
  store.seed()
  assert_eq(store.db.query("SELECT count(*) FROM users", [])[0].int(0), 3)
  assert_eq(
    store.db.query("SELECT password_hash FROM users WHERE id = 'alice'", [])[0].text(
      0,
    ),
    original_hash,
  )
  assert_true(original_hash.has_prefix("$2b$12$"))
  assert_true(store.login("alice", "incorrect") is None)
  assert_true(store.login("alice' OR 1=1 --", "Ourdocs123!") is None)
  let (alice, token) = store.login("Alice", "Ourdocs123!").unwrap()
  let (charlie, _) = store.login("charlie", "Ourdocs123!").unwrap()
  let (bob, _) = store.login("bob", "Ourdocs123!").unwrap()
  assert_eq(alice.main_space_id, "product")
  assert_eq(bob.main_space_id, "engineering")
  assert_eq(store.documents(alice, "product").length(), 4)
  assert_eq(store.documents(charlie, "product").length(), 4)
  assert_eq(store.documents(bob, "product").length(), 0)
  assert_true(store.space(alice, "engineering") is None)
  assert_true(store.document(alice, "architecture") is None)
  assert_true(store.document(bob, "welcome") is None)
  assert_true(store.document(alice, "missing") is None)
  let (_, blocks) = store.document(alice, "welcome").unwrap()
  assert_eq(blocks.length(), 6)
  for i, block in blocks {
    assert_eq(block.position, i)
    assert_eq(block.id, "welcome-p\{i}")
  }
  assert_eq(token.length(), 64)
  assert_true(store.current_user(token) is Some(_))
  assert_true(store.current_user("forged") is None)
  let stored = store.db.query(
    "SELECT token_hash FROM sessions WHERE user_id = 'alice'",
    [],
  )[0].text(0)
  assert_true(stored != token)
  store.logout(token)
  assert_true(store.current_user(token) is None)
  let (_, expiring) = store.login("alice", "Ourdocs123!").unwrap()
  store.db.execute("UPDATE sessions SET expires_at = 0", []) |> ignore
  assert_true(store.current_user(expiring) is None)
  assert_true(store.db.query("PRAGMA foreign_key_check", []).is_empty())
}

///|
test "invalid main space membership cannot be committed" {
  let store = Store::open(":memory:")
  defer store.close()
  store.db.execute("INSERT INTO spaces VALUES ('test', 'Test', '')", [])
  |> ignore
  store.db.begin()
  store.db.execute(
    "INSERT INTO users VALUES ('u', 'u', 'User', 'hash', 'test')",
    [],
  )
  |> ignore
  let result = try {
    store.db.commit()
    false
  } catch {
    _ => true
  }
  assert_true(result)
  store.db.rollback()
  assert_true(store.db.query("SELECT id FROM users", []).is_empty())
}
