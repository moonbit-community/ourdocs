///|
test "pinned documents preserve account order and check document access" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let (bob, _) = store.login("bob", "Ourdocs123!").unwrap()
  let first = "welcome"
  let second = "product-notes"
  assert_eq(
    store.update_pinned_documents(alice, Pin(first)).map(doc => doc.id),
    [first],
  )
  assert_eq(
    store.update_pinned_documents(alice, Pin(second)).map(doc => doc.id),
    [first, second],
  )
  assert_eq(
    store.update_pinned_documents(alice, Pin(first)).map(doc => doc.id),
    [first, second],
  )
  assert_eq(
    store
    .update_pinned_documents(alice, Move(second, Some(first)))
    .map(doc => doc.id),
    [second, first],
  )
  assert_true(store.pinned_documents(bob).is_empty())
  try store.update_pinned_documents(bob, Pin(first)) catch {
    AccountError::Missing => ()
    error => raise error
  } noraise {
    _ => fail("An outsider pinned a document")
  }
  store.grant_document_share(first, bob.id, "viewer")
  assert_eq(store.update_pinned_documents(bob, Pin(first)).map(doc => doc.id), [
    first,
  ])
  store.db.execute(
    "DELETE FROM document_share_grants WHERE document_id=? AND user_id=?",
    [Text(first), Text(bob.id)],
  )
  |> ignore
  assert_true(store.pinned_documents(bob).is_empty())
  store.update_pinned_documents(bob, Unpin(first)) |> ignore
  store.grant_document_share(first, bob.id, "viewer")
  assert_true(store.pinned_documents(bob).is_empty())
  assert_eq(store.pinned_documents(alice).map(doc => doc.id), [second, first])
  store.trash_document(alice, second)
  assert_eq(store.pinned_documents(alice).map(doc => doc.id), [first])
}
