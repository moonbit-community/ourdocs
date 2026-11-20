///|
test "document contributions follow accepted changes and keep their first edit order" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let (charlie, _) = store.login("charlie", "Ourdocs123!").unwrap()
  let (bob, _) = store.login("bob", "Ourdocs123!").unwrap()
  let id = "welcome"
  let initial = store.document_state(alice, id).unwrap()
  let document = store.document_metadata(alice, id).unwrap()
  assert_true(store.document_contributors(bob, id) is None)
  assert_true(
    store.rename_document(charlie, id, document.title, 1) is Renamed(_),
  )
  assert_true(
    store.rename_document(charlie, id, "Stale edit", 2) is Conflict(_),
  )
  assert_true(
    store.save_document_state(charlie, id, initial.state, 1, initial.revision)
    is Saved(_),
  )
  assert_true(store.apply_document_update(charlie, id, b"invalid") is Invalid)
  assert_eq(store.document_contributors(alice, id).unwrap().version, 0)

  assert_true(
    store.rename_document(charlie, id, "Charlie's edit", 1) is Renamed(_),
  )
  assert_eq(store.document_contributors_version(id), 1)
  let draft = test_state_session(initial, 315UL)
  defer draft.destroy()
  draft.dispatch(Insert("New text "))
  let update = draft.export_update()
  guard store.create_document_share(alice, id, "viewer")
    is { "token": String(viewer), .. } else {
    fail("Expected a read-only share token")
  }
  assert_eq(store.claim_document_share(bob, viewer), id)
  assert_true(store.apply_document_update(bob, id, update) is Missing)
  assert_true(store.rename_document(bob, id, "No access to edit", 2) is Missing)
  assert_eq(store.document_contributors(bob, id).unwrap().people.length(), 1)

  guard store.create_document_share(alice, id, "editor")
    is { "token": String(editor), .. } else {
    fail("Expected an editable share token")
  }
  assert_eq(store.claim_document_share(bob, editor), id)
  assert_true(store.apply_document_update(bob, id, update) is Saved(_))
  assert_true(store.apply_document_update(bob, id, update) is Saved(_))
  assert_true(
    store.rename_document(alice, id, "Author's edit", 2) is Renamed(_),
  )
  assert_true(
    store.rename_document(charlie, id, "Charlie's second edit", 3) is Renamed(_),
  )
  let roster = store.document_contributors(alice, id).unwrap()
  assert_eq(roster.version, 2)
  assert_eq(roster.people.map(person => person.id), [charlie.id, bob.id])
  assert_eq(store.document_metadata(alice, id).unwrap().author_id, alice.id)
  assert_false(store.document_access(bob, id).unwrap().can_share)
}

///|
test "document updates roll back when contributor attribution fails" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (charlie, _) = store.login("charlie", "Ourdocs123!").unwrap()
  let id = "welcome"
  let before = store.document_state(charlie, id).unwrap()
  let document = store.document_metadata(charlie, id).unwrap()
  let draft = test_state_session(before, 316UL)
  defer draft.destroy()
  draft.dispatch(Insert("This update must roll back "))
  store.db.exec_script(
    "CREATE TRIGGER fail_contribution BEFORE INSERT ON document_contributors BEGIN SELECT RAISE(ABORT, 'test failure'); END;",
  )
  let body_failed = try {
    store.apply_document_update(charlie, id, draft.export_update()) |> ignore
    false
  } catch {
    _ => true
  }
  let title_failed = try {
    store.rename_document(
      charlie,
      id,
      "This title must roll back",
      document.title_revision,
    )
    |> ignore
    false
  } catch {
    _ => true
  }
  assert_true(body_failed && title_failed)
  assert_eq(store.document_state(charlie, id).unwrap().state, before.state)
  assert_eq(store.document_metadata(charlie, id).unwrap().title, document.title)
  assert_eq(store.document_contributors_version(id), 0)
}
