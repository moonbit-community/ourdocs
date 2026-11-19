///|
test "divider activation is transactional and rejects pre-divider writers" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let initial = store.document_state(alice, "welcome").unwrap()
  let session = test_state_session(initial, 971UL)
  defer session.destroy()
  session.dispatch(InsertDivider)
  assert_eq(session.required_schema(), 6)
  for schema in [1, 2, 3, 4, 5] {
    assert_true(
      store.apply_document_update(
        alice,
        "welcome",
        session.export_update(),
        supported_schema=schema,
      )
      is Invalid,
    )
  }
  store.db.exec_script(
    "CREATE TRIGGER fail_divider_save BEFORE UPDATE ON documents BEGIN SELECT RAISE(ABORT, 'injected divider failure'); END;",
  )
  let failed = try {
    store.apply_document_update(alice, "welcome", session.export_update())
    |> ignore
    false
  } catch {
    _ => true
  }
  assert_true(failed)
  assert_eq(store.db.query("PRAGMA user_version", [])[0].int(0), 2)
  store.db.exec_script("DROP TRIGGER fail_divider_save;")
  let saved = match
    store.apply_document_update(alice, "welcome", session.export_update()) {
    Saved(content) => content
    _ => fail("divider must save")
  }
  assert_eq(saved.schema_version, 6)
  assert_eq(store.db.query("PRAGMA user_version", [])[0].int(0), 7)
  let restored = test_state_session(saved, 972UL)
  defer restored.destroy()
  assert_eq(restored.view().snapshot.document, session.view().snapshot.document)
  session.dispatch(Undo)
  let undone = match
    store.apply_document_update(alice, "welcome", session.export_update()) {
    Saved(content) => content
    _ => fail("divider undo must save")
  }
  assert_eq(undone.schema_version, 6)
  assert_true(store.db.query("PRAGMA foreign_key_check", []).is_empty())
}
