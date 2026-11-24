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

///|
test "deadlines migrate existing todo documents and reject older writers" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let initial = store.document_state(alice, "welcome").unwrap()
  let session = test_state_session(initial, 1843UL)
  defer session.destroy()
  session.dispatch(SetKind(Todo(false, 0)))
  guard store.apply_document_update(alice, "welcome", session.export_update())
    is Saved(_) else {
    fail("A regular todo must persist")
  }
  let due : @core.TodoDue = {
    date: "2028-02-29",
    time: "09:30",
    zone: "UTC",
    epoch_seconds: Some(1835429400L),
  }
  session.dispatch(SetTodoDue("welcome-p0", Some(due)))
  assert_true(
    store.apply_document_update(
      alice,
      "welcome",
      session.export_update(),
      supported_schema=11,
    )
    is Invalid,
  )
  assert_eq(store.db.query("PRAGMA user_version", [])[0].int(0), 10)
  guard store.apply_document_update(alice, "welcome", session.export_update())
    is Saved(saved) else {
    fail("The deadline must persist")
  }
  assert_eq(saved.schema_version, 12)
  assert_eq(store.db.query("PRAGMA user_version", [])[0].int(0), 13)
  let restored = test_state_session(saved, 1844UL)
  defer restored.destroy()
  assert_eq(
    restored.view().snapshot.document.leaves()[0].kind,
    @core.ScheduledTodo(false, 0, due),
  )
  restored.dispatch(SetTodoDue("welcome-p0", None))
  guard store.apply_document_update(alice, "welcome", restored.export_update())
    is Saved(cleared) else {
    fail("Clearing the deadline must persist")
  }
  assert_eq(cleared.schema_version, 12)
}
