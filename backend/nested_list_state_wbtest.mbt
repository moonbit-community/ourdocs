///|
test "nested list activation rejects flat readers rolls back atomically and preserves migration metadata" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, token) = store.login("alice", "Ourdocs123!").unwrap()
  let initial = store.document_state(alice, "welcome").unwrap()
  let session = test_state_session(initial, 821UL)
  defer session.destroy()
  let leaves = session.view().snapshot.document.leaves()
  session.dispatch_group([
    Select(0, session.view().snapshot.document.plain_text().length()),
    SetKind(NumberedList),
  ])
  let flat = match
    store.apply_document_update(alice, "welcome", session.export_update()) {
    Saved(content) => content
    _ => fail("flat list must save")
  }
  assert_eq(flat.schema_version, 3)
  let another = store.document_state(alice, "design-principles").unwrap()
  session.dispatch_group([Select(leaves[1].start, leaves[1].start), IndentList])
  assert_eq(session.required_schema(), 4)
  for supported in [1, 2, 3] {
    assert_true(
      store.apply_document_update(
        alice,
        "welcome",
        session.export_update(),
        supported_schema=supported,
      )
      is Invalid,
    )
    assert_eq(
      store.document_state(alice, "welcome").unwrap().to_json(),
      flat.to_json(),
    )
  }
  store.db.exec_script(
    "CREATE TRIGGER fail_nested_save BEFORE UPDATE ON documents BEGIN SELECT RAISE(ABORT, 'injected nesting failure'); END;",
  )
  let failed = try {
    store.apply_document_update(alice, "welcome", session.export_update())
    |> ignore
    false
  } catch {
    _ => true
  }
  assert_true(failed)
  assert_eq(store.db.query("PRAGMA user_version", [])[0].int(0), 4)
  assert_eq(
    store.document_state(alice, "welcome").unwrap().to_json(),
    flat.to_json(),
  )
  store.db.exec_script("DROP TRIGGER fail_nested_save;")
  let saved = match
    store.apply_document_update(alice, "welcome", session.export_update()) {
    Saved(content) => content
    _ => fail("nested list must save")
  }
  assert_eq(saved.schema_version, 4)
  assert_eq(store.db.query("PRAGMA user_version", [])[0].int(0), 5)
  assert_eq(
    store.document_state(alice, "design-principles").unwrap().to_json(),
    another.to_json(),
  )
  assert_true(store.current_user(token) is Some(_))
  let restored = test_state_session(saved, 822UL)
  defer restored.destroy()
  assert_eq(restored.view().snapshot.document, session.view().snapshot.document)
  assert_true(
    store.save_document_state(alice, "welcome", flat.state, 3, saved.revision)
    is Invalid,
  )
  session.dispatch(Undo)
  let undone = match
    store.apply_document_update(alice, "welcome", session.export_update()) {
    Saved(content) => content
    _ => fail("nested undo must save")
  }
  assert_eq(undone.schema_version, 4)
  assert_true(store.db.query("PRAGMA foreign_key_check", []).is_empty())
}
