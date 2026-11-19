///|
test "space order is personal persistent and cannot include inaccessible or duplicate spaces" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let (bob, _) = store.login("bob", "Ourdocs123!").unwrap()
  let project = store.create_space(alice, "a".repeat(32), "Reading group", "")
  let original = store.spaces(alice).map(choice => choice.space.id)
  let bob_order = store.spaces(bob).map(choice => choice.space.id)
  let order = [project.id, "product", alice.main_space_id + "-unused"]
  // The first valid member must not be persisted before the invalid one fails.
  try store.reorder_spaces(alice, order) catch {
    AccountError::Invalid(_) => ()
    error => raise error
  } noraise {
    _ => fail("Invalid order accepted")
  }
  assert_eq(store.spaces(alice).map(choice => choice.space.id), original)
  let personal = store
    .spaces(alice)
    .iter()
    .find_first(choice => choice.personal)
    .unwrap().space.id
  let order = [project.id, "product", personal]
  store.reorder_spaces(alice, order)
  assert_eq(store.spaces(alice).map(choice => choice.space.id), order)
  assert_eq(store.spaces(bob).map(choice => choice.space.id), bob_order)
  for invalid in [["product", "product"], ["product", "engineering"], []] {
    try store.reorder_spaces(alice, invalid) catch {
      AccountError::Invalid(_) => ()
      error => raise error
    } noraise {
      _ => fail("Invalid order accepted")
    }
    assert_eq(store.spaces(alice).map(choice => choice.space.id), order)
  }
  let later = store.create_space(alice, "b".repeat(32), "Another project", "")
  assert_eq(
    store.spaces(alice).map(choice => choice.space.id),
    [..order, later.id],
  )
  assert_true(store.db.query("PRAGMA foreign_key_check", []).is_empty())
}
