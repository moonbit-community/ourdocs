///|
test "recently opened documents are bounded, private, and filtered by current access" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let (bob, _) = store.login("bob", "Ourdocs123!").unwrap()
  let ids : Array[String] = []
  for index in 0..<(recent_document_limit + 2) {
    let id = "recent-\{index}"
    store.db.execute(
      "INSERT INTO documents(id,space_id,title,summary,author_id) VALUES (?,'product',?,'',?)",
      [Text(id), Text(id), Text(alice.id)],
    )
    |> ignore
    store.record_recent_document(alice, id) |> ignore
    ids.push(id)
  }
  let recent_ids = store.recent_documents(alice).map(doc => doc.id)
  assert_eq(recent_ids, ids[2:].to_owned().rev())
  assert_eq(
    store.db.query("SELECT count(*) FROM recent_documents", [])[0].int(0),
    recent_document_limit,
  )
  assert_true(store.recent_documents(bob).is_empty())

  let id = ids[2]
  let reopened = store.record_recent_document(alice, id)
  assert_eq(reopened[0].id, id)
  assert_eq(reopened.length(), recent_document_limit)
  store.db.execute("UPDATE documents SET title='Renamed' WHERE id=?", [Text(id)])
  |> ignore
  assert_eq(store.recent_documents(alice)[0].title, "Renamed")

  try store.record_recent_document(bob, id) catch {
    AccountError::Missing => ()
    error => raise error
  } noraise {
    _ => fail("An outsider recorded a document")
  }
  store.grant_document_share(id, bob.id, "viewer")
  let other = ids[3]
  store.grant_document_share(other, bob.id, "viewer")
  assert_eq(store.record_recent_document(bob, id)[0].id, id)
  let imported = store.import_recent_documents(bob, [other, ids[4], id])
  assert_eq(imported.map(doc => doc.id), [id, other])
  store.db.execute(
    "DELETE FROM document_share_grants WHERE document_id=? AND user_id=?",
    [Text(id), Text(bob.id)],
  )
  |> ignore
  assert_eq(store.recent_documents(bob).map(doc => doc.id), [other])

  store.trash_document(alice, id)
  assert_eq(store.recent_documents(alice).length(), recent_document_limit - 1)
}
