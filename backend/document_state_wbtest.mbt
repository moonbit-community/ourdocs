///|
fn test_state_session(
  state : DocumentState,
  client : UInt64,
) -> @collab.Session raise {
  @collab.Session::join(client_id=client, @base64.decode(state.state)).unwrap()
}

///|
test "document state bootstraps once, retains block identities and stores bytes" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let initial = store.document_state(alice, "welcome").unwrap()
  let again = store.document_state(alice, "welcome").unwrap()
  assert_eq(initial.state, again.state)
  assert_eq(initial.revision, 1)
  let session = test_state_session(initial, 101UL)
  defer session.destroy()
  let (_, legacy) = store.document(alice, "welcome").unwrap()
  let leaves = session.view().snapshot.document.leaves()
  assert_eq(leaves.length(), legacy.length())
  for i, leaf in leaves {
    assert_eq(leaf.id, legacy[i].id)
    assert_eq(leaf.text, legacy[i].content)
  }
  let raw = store.db.query(
      "SELECT typeof(state) AS kind, state FROM document_states WHERE document_id = 'welcome'",
      [],
    )[0]
  assert_eq(raw.text_by("kind"), "blob")
  assert_eq(raw.blob_by("state"), @base64.decode(initial.state))
  // The legacy table ceases to be the authority once state has been initialized.
  store.db.execute(
    "UPDATE blocks SET content = 'obsolete' WHERE document_id = 'welcome'",
    [],
  )
  |> ignore
  assert_eq(
    store.document_state(alice, "welcome").unwrap().state,
    initial.state,
  )
}

///|
test "conditional saves merge competing tabs and preserve local undo" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let (charlie, _) = store.login("charlie", "Ourdocs123!").unwrap()
  let initial = store.document_state(alice, "welcome").unwrap()
  let a = test_state_session(initial, 201UL)
  let b = test_state_session(initial, 202UL)
  defer a.destroy()
  defer b.destroy()
  a.dispatch(Insert("Alice  中文 "))
  b.dispatch(Insert("Charlie "))
  let saved = match
    store.save_document_state(
      alice,
      "welcome",
      @base64.encode(a.export_update()[:]),
      1,
      initial.revision,
    ) {
    Saved(state) => state
    _ => fail("Expected successful save")
  }
  assert_eq(saved.revision, 2)
  let remote = match
    store.save_document_state(
      charlie,
      "welcome",
      @base64.encode(b.export_update()[:]),
      1,
      initial.revision,
    ) {
    Conflict(state) => state
    _ => fail("Expected revision conflict")
  }
  assert_eq(remote.state, saved.state)
  b.receive(@base64.decode(remote.state)).unwrap()
  let merged = match
    store.save_document_state(
      charlie,
      "welcome",
      @base64.encode(b.export_update()[:]),
      1,
      remote.revision,
    ) {
    Saved(state) => state
    _ => fail("Expected merged save")
  }
  a.receive(@base64.decode(merged.state)).unwrap()
  assert_eq(a.view().snapshot.document, b.view().snapshot.document)
  assert_true(
    a.view().snapshot.document.plain_text().contains("Alice  中文 "),
  )
  assert_true(a.view().snapshot.document.plain_text().contains("Charlie "))
  b.dispatch(Undo)
  assert_true(!b.view().snapshot.document.plain_text().contains("Charlie "))
  assert_true(
    b.view().snapshot.document.plain_text().contains("Alice  中文 "),
  )
  let restored = test_state_session(
    store.document_state(alice, "welcome").unwrap(),
    203UL,
  )
  defer restored.destroy()
  assert_eq(restored.view().snapshot.document, a.view().snapshot.document)
  assert_eq(
    store.db.query("SELECT updated_at FROM documents WHERE id = 'welcome'", [])[0].text(
      0,
    ),
    merged.updated_at,
  )
  // A stale full state with the current revision cannot drop accepted identities.
  let preserved = match
    store.save_document_state(
      alice,
      "welcome",
      initial.state,
      1,
      merged.revision,
    ) {
    Saved(state) => state
    _ => fail("Expected a merged state")
  }
  let restored = test_state_session(preserved, 204UL)
  defer restored.destroy()
  assert_eq(restored.view().snapshot.document, a.view().snapshot.document)
}

///|
test "state authorization and invalid saves do not mutate durable content" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let (bob, _) = store.login("bob", "Ourdocs123!").unwrap()
  assert_true(store.document_state(bob, "welcome") is None)
  assert_eq(
    store.db.query("SELECT count(*) FROM document_states", [])[0].int(0),
    0,
  )
  let initial = store.document_state(alice, "welcome").unwrap()
  assert_true(
    store.save_document_state(bob, "welcome", initial.state, 1, 1) is Missing,
  )
  assert_true(
    store.save_document_state(alice, "missing", initial.state, 1, 1) is Missing,
  )
  assert_true(
    store.save_document_state(alice, "welcome", initial.state, 2, 1) is Invalid,
  )
  assert_true(
    store.save_document_state(alice, "welcome", "!not base64", 1, 1) is Invalid,
  )
  assert_true(
    store.save_document_state(alice, "welcome", "AAAA", 1, 1) is Invalid,
  )
  assert_true(
    store.save_document_state(alice, "welcome", initial.state, 1, 0) is Invalid,
  )
  assert_true(
    store.save_document_state(alice, "welcome", "A".repeat(2796205), 1, 1)
    is TooLarge,
  )
  let after = store.document_state(alice, "welcome").unwrap()
  assert_eq(after.state, initial.state)
  assert_eq(after.revision, initial.revision)
  store.db.execute("DELETE FROM documents WHERE id = 'welcome'", []) |> ignore
  assert_eq(
    store.db.query("SELECT count(*) FROM document_states", [])[0].int(0),
    0,
  )
  assert_true(store.db.query("PRAGMA foreign_key_check", []).is_empty())
}

///|
test "incremental writes share snapshot authority and duplicate delivery is idempotent" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let (charlie, _) = store.login("charlie", "Ourdocs123!").unwrap()
  let (bob, _) = store.login("bob", "Ourdocs123!").unwrap()
  let initial = store.document_state(alice, "welcome").unwrap()
  let a = test_state_session(initial, 301UL)
  let b = test_state_session(initial, 302UL)
  defer a.destroy()
  defer b.destroy()
  let vector = a.state_vector()
  a.dispatch(Insert("Realtime 中文 "))
  let delta = a.diff(vector).unwrap()
  assert_true(delta.length() < a.export_update().length())
  let first = match store.apply_document_update(alice, "welcome", delta) {
    Saved(content) => content
    _ => fail("Delta must integrate into existing document")
  }
  let duplicate = match store.apply_document_update(alice, "welcome", delta) {
    Saved(content) => content
    _ => fail("Duplicate must be safe")
  }
  assert_eq(first.revision, duplicate.revision)
  assert_eq(first.state, duplicate.state)
  b.dispatch(Insert("HTTP "))
  let snapshot = match
    store.save_document_state(
      charlie,
      "welcome",
      @base64.encode(b.export_update()[:]),
      1,
      first.revision,
    ) {
    Saved(content) => content
    _ => fail("HTTP merges with the same authority")
  }
  let restored = test_state_session(snapshot, 303UL)
  defer restored.destroy()
  assert_true(
    restored.view().snapshot.document.plain_text().contains("Realtime 中文 "),
  )
  assert_true(restored.view().snapshot.document.plain_text().contains("HTTP "))
  // A deletion can change the document without advancing its insertion vector.
  let before_delete = a.state_vector()
  a.dispatch(Select(0, 3))
  a.dispatch(Backspace)
  assert_eq(a.state_vector(), before_delete)
  let deletion = a.diff(before_delete).unwrap()
  let deleted = match store.apply_document_update(alice, "welcome", deletion) {
    Saved(content) => content
    _ => fail("Deletion-only state must persist")
  }
  assert_true(deleted.revision > snapshot.revision)
  assert_true(store.apply_document_update(bob, "welcome", delta) is Missing)
  assert_true(store.apply_document_update(alice, "welcome", b"\xff") is Invalid)
  assert_eq(
    store.document_state(alice, "welcome").unwrap().state,
    deleted.state,
  )
}
