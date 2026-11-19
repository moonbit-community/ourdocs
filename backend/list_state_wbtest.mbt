///|
test "list state activation is atomic monotonic and rejects older writers" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, token) = store.login("alice", "Ourdocs123!").unwrap()
  let initial = store.document_state(alice, "welcome").unwrap()
  let session = test_state_session(initial, 811UL)
  defer session.destroy()
  session.dispatch(SetKind(BulletedList))
  assert_eq(session.required_schema(), 3)
  for supported in [1, 2] {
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
      initial.to_json(),
    )
  }
  assert_eq(store.db.query("PRAGMA user_version", [])[0].int(0), 2)
  store.db.exec_script(
    "CREATE TRIGGER fail_list_save BEFORE UPDATE ON documents BEGIN SELECT RAISE(ABORT, 'injected list failure'); END;",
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
  assert_eq(
    store.document_state(alice, "welcome").unwrap().to_json(),
    initial.to_json(),
  )
  store.db.exec_script("DROP TRIGGER fail_list_save;")
  let saved = match
    store.apply_document_update(alice, "welcome", session.export_update()) {
    Saved(content) => content
    _ => fail("list-capable writer must save")
  }
  assert_eq(saved.schema_version, 3)
  assert_eq(store.db.query("PRAGMA user_version", [])[0].int(0), 4)
  assert_true(store.current_user(token) is Some(_))
  let restored = test_state_session(saved, 812UL)
  defer restored.destroy()
  assert_eq(restored.view().snapshot.document, session.view().snapshot.document)
  assert_true(
    store.save_document_state(
      alice,
      "welcome",
      initial.state,
      2,
      saved.revision,
    )
    is Invalid,
  )
  session.dispatch(Undo)
  let undone = match
    store.apply_document_update(alice, "welcome", session.export_update()) {
    Saved(content) => content
    _ => fail("list undo must remain writable")
  }
  assert_eq(undone.schema_version, 3)
  assert_true(store.db.query("PRAGMA foreign_key_check", []).is_empty())
}

///|
test "version three migration preserves existing sorted states bytes revisions and sessions" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, token) = store.login("alice", "Ourdocs123!").unwrap()
  let initial = store.document_state(alice, "welcome").unwrap()
  let session = test_state_session(initial, 813UL)
  defer session.destroy()
  let leaves = session.view().snapshot.document.leaves()
  session.dispatch(MoveBlock(leaves[2].id, leaves[0].id, false))
  let sorted = match
    store.apply_document_update(alice, "welcome", session.export_update()) {
    Saved(content) => content
    _ => fail("sort must save")
  }
  assert_eq(sorted.schema_version, 2)
  store.db.begin()
  store.db.exec_script(list_migration)
  store.db.commit()
  assert_eq(
    store.document_state(alice, "welcome").unwrap().to_json(),
    sorted.to_json(),
  )
  assert_eq(store.db.query("PRAGMA user_version", [])[0].int(0), 4)
  assert_true(store.current_user(token) is Some(_))
  store.db.execute("UPDATE document_states SET schema_version = 3", [])
  |> ignore
  assert_true(store.db.query("PRAGMA foreign_key_check", []).is_empty())
}
