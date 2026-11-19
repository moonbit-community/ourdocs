///|
test "nested tables persist without flattening their structural scopes" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let initial = store.document_state(alice, "welcome").unwrap()
  let session = test_state_session(initial, 985UL)
  defer session.destroy()
  session.dispatch(InsertTable("welcome-p0", false))
  let doc = session.view().snapshot.document
  let outer = doc.blocks[0].id()
  let first = doc.block_leaves(outer)[0].id
  session.dispatch(InsertTable(first, false))
  session.dispatch(Insert("Nested content 中文"))
  let nested = session.view().snapshot.document
  assert_eq(nested.table_definitions().length(), 2)
  assert_eq(nested.validate(), None)
  guard store.apply_document_update(alice, "welcome", session.export_update())
    is Saved(saved) else {
    fail("A nested table update must persist")
  }
  let restored = test_state_session(saved, 986UL)
  defer restored.destroy()
  assert_eq(restored.view().snapshot.document, nested)
}
