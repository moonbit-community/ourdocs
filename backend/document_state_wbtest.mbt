///|
fn test_state_session(
  state : DocumentState,
  client : UInt64,
) -> @collab.Session raise {
  @collab.Session::join(client_id=client, @base64.decode(state.state)).unwrap()
}

///|
test "sorted states upgrade monotonically and reject clients without order support" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let initial = store.document_state(alice, "welcome").unwrap()
  let a = test_state_session(initial, 401UL)
  defer a.destroy()
  let leaves = a.view().snapshot.document.leaves()
  a.dispatch(MoveBlock(leaves[2].id, leaves[0].id, false))
  let bytes = @base64.encode(a.export_update()[:])
  assert_true(
    store.apply_document_update(
      alice,
      "welcome",
      a.export_update(),
      supported_schema=1,
    )
    is Invalid,
  )
  assert_true(
    store.save_document_state(alice, "welcome", bytes, 1, 1) is Invalid,
  )
  assert_eq(store.document_state(alice, "welcome").unwrap().revision, 1)
  assert_eq(store.db.query("PRAGMA user_version", [])[0].int(0), 2)
  let saved = match store.save_document_state(alice, "welcome", bytes, 2, 1) {
    Saved(content) => content
    _ => fail("Order-capable snapshots must persist")
  }
  assert_eq(saved.schema_version, 2)
  assert_eq(store.db.query("PRAGMA user_version", [])[0].int(0), 3)
  let restored = test_state_session(saved, 402UL)
  defer restored.destroy()
  assert_eq(restored.view().snapshot.document, a.view().snapshot.document)
  assert_true(
    store.save_document_state(
      alice,
      "welcome",
      initial.state,
      1,
      saved.revision,
    )
    is Invalid,
  )
  a.dispatch(Undo)
  let undone = match
    store.apply_document_update(alice, "welcome", a.export_update()) {
    Saved(content) => content
    _ => fail("Undo must persist through the same authority")
  }
  assert_eq(undone.schema_version, 2)
  let restored = test_state_session(undone, 403UL)
  defer restored.destroy()
  assert_eq(
    restored.view().snapshot.document.leaves().map(l => l.id),
    leaves.map(l => l.id),
  )
}

///|
test "failed sorted commit rolls back database activation and canonical state together" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let initial = store.document_state(alice, "welcome").unwrap()
  let session = test_state_session(initial, 404UL)
  defer session.destroy()
  let leaves = session.view().snapshot.document.leaves()
  session.dispatch(MoveBlock(leaves[2].id, leaves[0].id, false))
  store.db.exec_script(
    "CREATE TRIGGER fail_sorted_save BEFORE UPDATE ON documents BEGIN SELECT RAISE(ABORT, 'injected save failure'); END;",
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
  let unchanged = store.document_state(alice, "welcome").unwrap()
  assert_eq(unchanged.state, initial.state)
  assert_eq(unchanged.revision, initial.revision)
  assert_eq(unchanged.schema_version, 1)
  assert_true(
    store.db
    .query("SELECT name FROM sqlite_master WHERE name = 'document_states_v2'", [])
    .is_empty(),
  )
  store.db.exec_script("DROP TRIGGER fail_sorted_save;")
  assert_true(
    store.apply_document_update(alice, "welcome", session.export_update())
    is Saved(_),
  )
  assert_eq(store.db.query("PRAGMA user_version", [])[0].int(0), 3)
}

///|
test "version two table migration preserves canonical bytes revisions and sessions" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, token) = store.login("alice", "Ourdocs123!").unwrap()
  let initial = store.document_state(alice, "welcome").unwrap()
  // Recreate the deployed v2 constraint before running the actual migration.
  let legacy =
    #|ALTER TABLE document_states RENAME TO saved_states;
    #|CREATE TABLE document_states (
    #| document_id TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
    #| state BLOB NOT NULL,
    #| schema_version INTEGER NOT NULL CHECK (schema_version = 1),
    #| revision INTEGER NOT NULL CHECK (revision > 0),
    #| updated_at TEXT NOT NULL
    #|);
    #|INSERT INTO document_states SELECT * FROM saved_states;
    #|DROP TABLE saved_states;
    #|PRAGMA user_version = 2;
  store.db.exec_script(legacy)
  store.db.begin()
  store.db.exec_script(order_migration)
  store.db.commit()
  assert_eq(store.db.query("PRAGMA user_version", [])[0].int(0), 3)
  let restored = store.document_state(alice, "welcome").unwrap()
  assert_eq(restored.state, initial.state)
  assert_eq(restored.revision, initial.revision)
  assert_eq(restored.updated_at, initial.updated_at)
  assert_true(store.current_user(token) is Some(_))
  store.db.execute("UPDATE document_states SET schema_version = 2", [])
  |> ignore
  assert_true(store.db.query("PRAGMA foreign_key_check", []).is_empty())
  store.db.execute("DELETE FROM documents WHERE id = 'welcome'", []) |> ignore
  assert_eq(
    store.db.query("SELECT count(*) FROM document_states", [])[0].int(0),
    0,
  )
}

///|
test "document state bootstraps once, retains block identities and stores bytes" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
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
  store.seed_for_test()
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
  store.seed_for_test()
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
    store.save_document_state(alice, "welcome", initial.state, 15, 1) is Invalid,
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
  store.seed_for_test()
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

///|
test "search backfill keeps titles available for unreadable document states" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed(rich_documents=true)
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  assert_true(
    store
    .search_documents(alice, "product", "shared workspace")
    .iter()
    .any(hit => hit.id == "welcome"),
  )
  store.db.execute("DELETE FROM database_migrations", []) |> ignore
  let unreadable = b"\xff"
  store.db.execute(
    "UPDATE document_states SET state=?,revision=revision+1 WHERE document_id='welcome'",
    [Blob(unreadable)],
  )
  |> ignore
  assert_eq(store.migrate_database(), 1)
  assert_true(
    store
    .search_documents(alice, "product", "Welcome to our shared space")
    .iter()
    .any(hit => hit.id == "welcome"),
  )
  assert_true(
    store
    .search_documents(alice, "product", "shared workspace")
    .iter()
    .all(hit => hit.id != "welcome"),
  )
  assert_eq(
    store.db.query(
      "SELECT state FROM document_states WHERE document_id='welcome'",
      [],
    )[0].blob(0),
    unreadable,
  )
  assert_eq(store.migrate_database(), 0)
}

///|
test "search snippets clip at word boundaries and mark their omitted prefix" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed(rich_documents=true)
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let result = store
    .search_documents(alice, "product", "flow")
    .filter(hit => hit.id == "weekly-notes")[0]
  let comment = result.comment.unwrap()
  let excerpt = comment.snippet.map(part => part.text).join("")
  assert_true(excerpt.has_prefix("… part of the review"))
  assert_false(excerpt.has_prefix("t part"))
  store.db.execute(
    "UPDATE document_comment_messages SET body=? WHERE thread_id=?",
    [Text("x".repeat(80) + "needle trailing"), Text(comment.thread)],
  )
  |> ignore
  let long_word = store
    .search_documents(alice, "product", "needle")
    .filter(hit => hit.id == "weekly-notes")[0].comment.unwrap().snippet
    .map(part => part.text)
    .join("")
  assert_true(long_word.has_prefix("… needle trailing"))
}

///|
test "PostgreSQL preserves CRDT edits, conflicts, and mention occurrences" {
  guard @env.get_env_var("OURDOCS_TEST_PG_DSN") is Some(dsn) else { return }
  let store = Store::open_postgres(dsn)
  defer store.close()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let (charlie, _) = store.login("charlie", "Ourdocs123!").unwrap()
  guard store.create_document(
      alice,
      "product",
      random_hex(16),
      "PostgreSQL collaboration",
    )
    is Created(document) else {
    fail("Could not create a PostgreSQL collaboration fixture.")
  }
  let initial = store.document_state(alice, document.id).unwrap()
  let writer = test_state_session(initial, 405UL)
  defer writer.destroy()
  writer.dispatch(Insert("协作文档"))
  let occurrence = random_hex(16)
  add_test_mention(writer, occurrence, charlie.id, charlie.display_name)
  let update = writer.export_update()
  let saved = match store.apply_document_update(alice, document.id, update) {
    Saved(state) => state
    _ => fail("The PostgreSQL store did not persist the edit.")
  }
  assert_eq(saved.revision, initial.revision + 1)
  assert_eq(
    store.apply_document_update(alice, document.id, update) is Saved(_),
    true,
  )
  assert_true(
    store.save_document_state(
      alice,
      document.id,
      initial.state,
      13,
      initial.revision,
    )
    is Conflict(_),
  )
  let other = Store::open_postgres(dsn)
  defer other.close()
  let restored = other.document_state(charlie, document.id).unwrap()
  assert_eq(restored.revision, saved.revision)
  let hits = other.search_documents(charlie, "product", "协作文档")
  assert_true(
    hits
    .iter()
    .any(hit => {
      hit.id == document.id &&
      hit.blocks
      .iter()
      .any(block => {
        block.block_id == writer.view().snapshot.document.leaves()[0].id &&
        block.snippet.iter().any(part => part.matched)
      })
    }),
  )
  assert_true(
    other.search_documents(charlie, "engineering", "协作文档").is_empty(),
  )
  let reader = test_state_session(restored, 406UL)
  defer reader.destroy()
  assert_eq(reader.view().snapshot.document, writer.view().snapshot.document)
  let mentions = other.db.query(
    "SELECT recipient_id FROM document_mentions WHERE document_id=? AND mention_id=?",
    [Text(document.id), Text(occurrence)],
  )
  assert_eq(mentions.length(), 1)
  assert_eq(mentions[0].text(0), charlie.id)
}
