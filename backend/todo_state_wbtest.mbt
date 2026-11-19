///|
test "todo documents activate storage transactionally and gate older readers" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let initial = store.document_state(alice, "welcome").unwrap()
  let session = test_state_session(initial, 1841UL)
  defer session.destroy()
  session.dispatch(SetKind(Todo(false, 0)))
  session.dispatch(SetTodoChecked("welcome-p0", true))
  assert_eq(session.required_schema(), 9)
  assert_true(
    store.apply_document_update(
      alice,
      "welcome",
      session.export_update(),
      supported_schema=8,
    )
    is Invalid,
  )
  assert_eq(store.db.query("PRAGMA user_version", [])[0].int(0), 2)
  guard store.apply_document_update(alice, "welcome", session.export_update())
    is Saved(saved) else {
    fail("A todo-capable update must persist")
  }
  assert_eq(saved.schema_version, 9)
  assert_eq(store.db.query("PRAGMA user_version", [])[0].int(0), 10)
  let restored = test_state_session(saved, 1842UL)
  defer restored.destroy()
  assert_eq(restored.view().snapshot.document, session.view().snapshot.document)
  assert_eq(
    restored.view().snapshot.document.leaves()[0].kind,
    @core.Todo(true, 0),
  )
}
