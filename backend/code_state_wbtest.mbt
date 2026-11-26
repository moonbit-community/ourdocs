///|
test "code schema activation rejects old writers rolls back and restores source" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let initial = store.document_state(alice, "welcome").unwrap()
  let session = test_state_session(initial, 951UL)
  defer session.destroy()
  session.dispatch_group([
    Select(0, session.view().snapshot.document.plain_text().length()),
    SetKind(CodeBlock("moonbit")),
    Insert("fn main {\n  println(\"😀\")\n}\n"),
  ])
  assert_eq(session.required_schema(), 5)
  for schema in [1, 2, 3, 4] {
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
    "CREATE TRIGGER fail_code_save BEFORE UPDATE ON documents BEGIN SELECT RAISE(ABORT, 'injected code failure'); END;",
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
  store.db.exec_script("DROP TRIGGER fail_code_save;")
  let saved = match
    store.apply_document_update(alice, "welcome", session.export_update()) {
    Saved(content) => content
    _ => fail("code must save")
  }
  assert_eq(saved.schema_version, 5)
  assert_eq(store.db.query("PRAGMA user_version", [])[0].int(0), 6)
  let restored = test_state_session(saved, 952UL)
  defer restored.destroy()
  assert_eq(restored.view().snapshot.document, session.view().snapshot.document)
  session.dispatch(Undo)
  let undone = match
    store.apply_document_update(alice, "welcome", session.export_update()) {
    Saved(content) => content
    _ => fail("code undo must save")
  }
  assert_eq(undone.schema_version, 5)
  assert_true(store.db.query("PRAGMA foreign_key_check", []).is_empty())
}

///|
test "expanded code languages require the new reader capability once saved" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let initial = store.document_state(alice, "welcome").unwrap()
  let session = test_state_session(initial, 961UL)
  defer session.destroy()
  session.dispatch_group([
    Select(0, session.view().snapshot.document.plain_text().length()),
    SetKind(CodeBlock("dockerfile")),
    Insert("FROM scratch\n"),
  ])
  assert_eq(session.required_schema(), 13)
  assert_true(
    store.apply_document_update(
      alice,
      "welcome",
      session.export_update(),
      supported_schema=12,
    )
    is Invalid,
  )
  assert_eq(store.db.query("PRAGMA user_version", [])[0].int(0), 2)
  let saved = match
    store.apply_document_update(alice, "welcome", session.export_update()) {
    Saved(content) => content
    _ => fail("expanded code must save")
  }
  assert_eq(saved.schema_version, 13)
  assert_eq(store.db.query("PRAGMA user_version", [])[0].int(0), 14)
  let restored = test_state_session(saved, 962UL)
  defer restored.destroy()
  assert_eq(restored.view().snapshot.document, session.view().snapshot.document)
  session.dispatch(Undo)
  let undone = match
    store.apply_document_update(alice, "welcome", session.export_update()) {
    Saved(content) => content
    _ => fail("undo must retain the expanded reader capability")
  }
  assert_eq(undone.schema_version, 13)
  assert_true(store.db.query("PRAGMA foreign_key_check", []).is_empty())
}
