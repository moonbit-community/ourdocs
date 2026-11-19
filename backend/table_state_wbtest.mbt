///|
test "table documents persist with reader gating and rollback-safe activation" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let initial = store.document_state(alice, "welcome").unwrap()
  let session = test_state_session(initial, 920UL)
  defer session.destroy()
  session.dispatch(InsertTable("welcome-p0", true))
  assert_eq(session.required_schema(), 8)
  assert_true(
    store.apply_document_update(
      alice,
      "welcome",
      session.export_update(),
      supported_schema=7,
    )
    is Invalid,
  )
  assert_eq(store.db.query("PRAGMA user_version", [])[0].int(0), 2)
  let result = store.apply_document_update(
    alice,
    "welcome",
    session.export_update(),
  )
  guard result is Saved(saved) else {
    fail("A table-capable update must persist")
  }
  assert_eq(saved.schema_version, 8)
  assert_eq(store.db.query("PRAGMA user_version", [])[0].int(0), 9)
  let restored = test_state_session(saved, 921UL)
  defer restored.destroy()
  assert_eq(restored.view().snapshot.document, session.view().snapshot.document)
  assert_true(
    store.save_document_state(
      alice,
      "welcome",
      initial.state,
      7,
      saved.revision,
    )
    is Invalid,
  )
}
