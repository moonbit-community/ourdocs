///|
test "document creation is authorized atomic and retry safe" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let (bob, _) = store.login("bob", "Ourdocs123!").unwrap()
  let key = "0123456789abcdef0123456789abcdef"
  assert_true(
    store.create_document(alice, "engineering", key, "Title") is Missing,
  )
  assert_true(store.create_document(alice, "product", key, " ") is Invalid)
  assert_true(
    store.create_document(alice, "product", "invalid", "Title") is Invalid,
  )
  let document = match
    store.create_document(
      alice, "product", key, "  New 中文 👩🏽‍💻  ",
    ) {
    Created(document) => document
    _ => fail("Expected a created document")
  }
  assert_eq(document.title, "New 中文 👩🏽‍💻")
  assert_eq(document.title_revision, 1)
  assert_eq(document.author, alice.display_name)
  assert_eq(store.documents(alice, "product").length(), 5)
  assert_true(store.document_metadata(bob, document.id) is None)
  let state = store.document_state(alice, document.id).unwrap()
  let session = test_state_session(state, 987UL)
  defer session.destroy()
  assert_eq(session.view().snapshot.document.leaves().length(), 1)
  assert_eq(session.view().snapshot.document.plain_text(), "")
  assert_eq(
    store.document_state(alice, document.id).unwrap().state,
    state.state,
  )
  let retried = match
    store.create_document(alice, "product", key, "A later retry") {
    Existing(document) => document
    _ => fail("Retry must return the same document")
  }
  assert_eq(retried.id, document.id)
  assert_eq(store.documents(alice, "product").length(), 5)
  store.db.exec_script(
    "CREATE TRIGGER fail_create BEFORE INSERT ON document_states BEGIN SELECT RAISE(ABORT, 'test failure'); END;",
  )
  let failed = try {
    ignore(
      store.create_document(
        alice, "product", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", "Rollback",
      ),
    )
    false
  } catch {
    _ => true
  }
  assert_true(failed)
  assert_eq(store.documents(alice, "product").length(), 5)
  assert_eq(
    store.db.query("SELECT count(*) FROM document_create_requests", [])[0].int(
      0,
    ),
    1,
  )
  assert_true(store.db.query("PRAGMA foreign_key_check", []).is_empty())
  store.db.exec_script("DROP TRIGGER fail_create;")
  let (charlie, _) = store.login("charlie", "Ourdocs123!").unwrap()
  let other = match
    store.create_document(charlie, "product", key, "Another author") {
    Created(document) => document
    _ => fail("Request keys must be scoped to each author")
  }
  assert_true(other.id != document.id)
  store.db.execute(
    "INSERT INTO space_members(space_id, user_id) VALUES ('product', 'bob')",
    [],
  )
  |> ignore
  assert_true(
    store.create_document(bob, "product", key, "Temporary access") is Created(_),
  )
  store.db.execute(
    "DELETE FROM space_members WHERE space_id = 'product' AND user_id = 'bob'",
    [],
  )
  |> ignore
  assert_true(
    store.create_document(bob, "product", key, "Retry after revocation")
    is Missing,
  )
}

///|
test "title edits retain body state and detect concurrent renames" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let (charlie, _) = store.login("charlie", "Ourdocs123!").unwrap()
  let (bob, _) = store.login("bob", "Ourdocs123!").unwrap()
  let initial = store.document_state(alice, "welcome").unwrap()
  let renamed = match
    store.rename_document(alice, "welcome", "  Updated title  ", 1) {
    Renamed(document) => document
    _ => fail("Expected a saved title")
  }
  assert_eq(renamed.title, "Updated title")
  assert_eq(renamed.title_revision, 2)
  assert_true(
    store.rename_document(charlie, "welcome", "Other title", 1) is Conflict(_),
  )
  assert_true(
    store.rename_document(alice, "welcome", "Updated title", 1) is Renamed(_),
  )
  assert_true(store.rename_document(bob, "welcome", "Denied", 2) is Missing)
  for title in ["", "  ", "a\nb", "a\tb", "a\u2028b", "a".repeat(201)] {
    assert_true(store.rename_document(alice, "welcome", title, 2) is Invalid)
  }
  let current = store.document_state(alice, "welcome").unwrap()
  assert_eq(current.state, initial.state)
  assert_eq(current.revision, initial.revision)
  assert_eq(
    store.document_metadata(alice, "welcome").unwrap().title,
    "Updated title",
  )
  assert_eq(store.db.query("PRAGMA user_version", [])[0].int(0), 2)
  store.db.exec_script(
    "CREATE TRIGGER fail_title BEFORE INSERT ON document_title_versions BEGIN SELECT RAISE(ABORT, 'test failure'); END;",
  )
  let failed = try {
    ignore(store.rename_document(alice, "welcome", "Must roll back", 2))
    false
  } catch {
    _ => true
  }
  assert_true(failed)
  assert_eq(
    store.document_metadata(alice, "welcome").unwrap().title,
    "Updated title",
  )
  assert_eq(
    store.document_metadata(alice, "welcome").unwrap().title_revision,
    2,
  )
}
