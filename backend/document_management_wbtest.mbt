///|
test "document trash revokes reads and writes while preserving state for exact restoration" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let (charlie, _) = store.login("charlie", "Ourdocs123!").unwrap()
  let (bob, _) = store.login("bob", "Ourdocs123!").unwrap()
  let before = store.document_state(alice, "welcome").unwrap()
  try store.trash_document(bob, "welcome") catch {
    AccountError::Missing => ()
    error => raise error
  } noraise {
    _ => fail("Outsider deleted a document")
  }
  store.trash_document(alice, "welcome")
  store.trash_document(alice, "welcome")
  assert_eq(store.documents(alice, "product").length(), 3)
  assert_true(store.document_metadata(charlie, "welcome") is None)
  assert_true(store.document_state(charlie, "welcome") is None)
  assert_true(
    store.save_document_state(
      charlie,
      "welcome",
      before.state,
      before.schema_version,
      before.revision,
    )
    is Missing,
  )
  assert_eq(store.trashed_documents(charlie, "product").length(), 1)
  assert_eq(
    store.db.query(
      "SELECT count(*) FROM document_states WHERE document_id='welcome'",
      [],
    )[0].int(0),
    1,
  )
  store.restore_document(charlie, "welcome") |> ignore
  let after = store.document_state(alice, "welcome").unwrap()
  assert_eq(after.state, before.state)
  assert_eq(after.revision, before.revision)
  assert_eq(store.documents(alice, "product").length(), 4)
  assert_true(store.trashed_documents(alice, "product").is_empty())
  assert_true(store.db.query("PRAGMA foreign_key_check", []).is_empty())
}

///|
test "document positions are stable before the first manual reorder" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let (charlie, _) = store.login("charlie", "Ourdocs123!").unwrap()
  store.db.execute("UPDATE documents SET updated_at='2000-01-01T00:00:00Z'", [])
  |> ignore
  let order = store.documents(alice, "product").map(doc => doc.id)
  let last = store.document_metadata(alice, order[order.length() - 1]).unwrap()
  store.rename_document(alice, last.id, "Edited in place", last.title_revision)
  |> ignore
  assert_eq(store.documents(charlie, "product").map(doc => doc.id), order)
  let initial = store.document_state(alice, order[1]).unwrap()
  let session = test_state_session(initial, 1101UL)
  defer session.destroy()
  session.dispatch(Insert("A body edit "))
  assert_true(
    store.save_document_state(
      alice,
      order[1],
      @base64.encode(session.export_update()[:]),
      initial.schema_version,
      initial.revision,
    )
    is Saved(_),
  )
  assert_eq(store.documents(charlie, "product").map(doc => doc.id), order)
  let created = match
    store.create_document(alice, "product", "e".repeat(32), "A new note") {
    Created(document) => document
    _ => fail("Expected a new document")
  }
  assert_eq(
    store.documents(charlie, "product").map(doc => doc.id),
    [created.id, ..order],
  )
  assert_eq(
    store.db.query("SELECT count(*) FROM document_order", [])[0].int(0),
    store.db.query("SELECT count(*) FROM documents", [])[0].int(0),
  )
}

///|
test "document order initialization preserves saved positions and retained trash" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  store.db.execute("DELETE FROM document_order", []) |> ignore
  let initial = store.db
    .query(
      "SELECT id FROM documents WHERE space_id='product' ORDER BY updated_at DESC,id",
      [],
    )
    .map(row => row.text(0))
  store.initialize_document_order()
  assert_eq(store.documents(alice, "product").map(doc => doc.id), initial)
  let manual = initial.rev()
  store.reorder_documents(alice, "product", manual)
  store.trash_document(alice, manual[1])
  let saved = store.db
    .query(
      "SELECT document_id,position FROM document_order ORDER BY document_id",
      [],
    )
    .map(row => (row.text(0), row.int(1)))
  store.db.execute("UPDATE documents SET updated_at='2099-01-01T00:00:00Z'", [])
  |> ignore
  store.initialize_document_order()
  store.initialize_document_order()
  assert_eq(
    store.db
    .query(
      "SELECT document_id,position FROM document_order ORDER BY document_id",
      [],
    )
    .map(row => (row.text(0), row.int(1))),
    saved,
  )
  store.restore_document(alice, manual[1]) |> ignore
  assert_eq(store.documents(alice, "product").map(doc => doc.id), manual)
  store.db.execute("DELETE FROM document_order WHERE document_id=?", [
    Text(manual[2]),
  ])
  |> ignore
  store.initialize_document_order()
  assert_eq(store.documents(alice, "product").map(doc => doc.id), [
    manual[0],
    manual[1],
    manual[3],
    manual[2],
  ])
  assert_eq(
    store.db.query("SELECT count(*) FROM document_order", [])[0].int(0),
    store.db.query("SELECT count(*) FROM documents", [])[0].int(0),
  )
}

///|
test "document ordering is shared atomic and unaffected by a title edit" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let (charlie, _) = store.login("charlie", "Ourdocs123!").unwrap()
  let order = store.documents(alice, "product").map(doc => doc.id).rev()
  store.reorder_documents(alice, "product", order)
  assert_eq(store.documents(charlie, "product").map(doc => doc.id), order)
  let doc = store.document_metadata(alice, order[2]).unwrap()
  store.rename_document(alice, doc.id, "Changed title", doc.title_revision)
  |> ignore
  assert_eq(store.documents(charlie, "product").map(doc => doc.id), order)
  for
    invalid in [
      [order[0], order[0]],
      [order[0], "architecture"],
      [order[0], "missing"],
    ] {
    try store.reorder_documents(alice, "product", invalid) catch {
      AccountError::Invalid(_) => ()
      error => raise error
    } noraise {
      _ => fail("Invalid order was saved")
    }
    assert_eq(store.documents(alice, "product").map(doc => doc.id), order)
  }
  store.trash_document(alice, order[1])
  store.restore_document(alice, order[1]) |> ignore
  assert_eq(store.documents(charlie, "product").map(doc => doc.id), order)
}

///|
test "folder order can save more than 512 documents in one operation" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let folder = store.create_folder(
      alice,
      "product",
      None,
      "Project plans",
      "a".repeat(32),
    ).id
  let root = store.documents(alice, "product").map(doc => doc.id)
  let order = Array::makei(513, index => "document-\{index}")
  for id in order {
    store.db.execute(
      "INSERT INTO documents(id,space_id,title,summary,author_id) VALUES (?,'product',?,'',?)",
      [Text(id), Text(id), Text(alice.id)],
    )
    |> ignore
    store.set_document_folder(id, Some(folder))
  }
  store.reorder_documents(
    alice,
    "product",
    order,
    scope=FolderOrder(Some(folder)),
  )
  assert_eq(
    store.documents(alice, "product").map(doc => doc.id),
    [..root, ..order],
  )
}

///|
test "trashed document attachments and CDN origin objects stay inaccessible until restoration" {
  let (store, alice, _, _) = attachment_test_setup()
  defer store.close()
  let attachment = test_reserve(store, alice, "1".repeat(32), 1000L)
  let attempt = store.begin_attachment_upload(
    alice,
    "welcome",
    attachment.id,
    "local",
    10,
    1000L,
  )
  store.complete_attachment_upload(alice, "welcome", attempt, 1001L) |> ignore
  let object = store.attachment_content(alice, "welcome", attachment.id, 1002L)
  store.trash_document(alice, "welcome")
  for mode in ["proxy", "origin"] {
    try {
      if mode == "proxy" {
        store.attachment_content(alice, "welcome", attachment.id, 1002L)
        |> ignore
      } else {
        store.attachment_origin_object(object.storage_id, object.object_key)
        |> ignore
      }
    } catch {
      AttachmentMissing => ()
      error => raise error
    } noraise {
      _ => fail("Trashed attachment remained accessible")
    }
  }
  store.restore_document(alice, "welcome") |> ignore
  assert_eq(
    store.attachment_content(alice, "welcome", attachment.id, 1002L).sha256,
    object.sha256,
  )
  assert_eq(
    store.attachment_origin_object(object.storage_id, object.object_key).sha256,
    object.sha256,
  )
}
