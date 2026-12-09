///|
test "MCP tokens store only a digest and honor read write scope and revocation" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let (bob, _) = store.login("bob", "Ourdocs123!").unwrap()
  let created = store.create_mcp_token(alice, "agent reader", "read", [
    "product",
  ])
  assert_true(created.token.has_prefix("odmcp_"))
  assert_eq(created.info.label, "agent reader")
  assert_eq(created.info.scopes, "read")
  assert_true(store.mcp_identity(created.token) is Some(_))
  assert_true(store.mcp_identity(created.token).unwrap().can_read())
  assert_false(store.mcp_identity(created.token).unwrap().can_write())
  assert_true(
    store.mcp_identity(created.token).unwrap().allows_space("product"),
  )
  assert_false(
    store.mcp_identity(created.token).unwrap().allows_space("engineering"),
  )
  assert_true(store.mcp_identity_by_user(bob.id) is Some(_))
  let stored_hash = store.db.query(
    "SELECT token_hash FROM mcp_tokens WHERE id=?",
    [@moondb.Text(created.info.id)],
  )[0].text(0)
  assert_true(stored_hash != created.token)
  assert_eq(store.mcp_tokens(alice).length(), 1)
  assert_true(store.revoke_mcp_token(alice, created.info.id))
  assert_true(store.mcp_identity(created.token) is None)
  assert_true(store.mcp_tokens(alice).is_empty())
}

///|
test "MCP documents search canonical text and append with revision and retry checks" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let (bob, _) = store.login("bob", "Ourdocs123!").unwrap()
  let request_id = "a".repeat(32)
  let (document, created, _) = store.create_document_for_mcp(
    alice,
    "product",
    None,
    "Release notes",
    "# Release\n\nSearchable orchid detail.",
    request_id,
  )
  assert_true(created)
  let (retried, created_again, _) = store.create_document_for_mcp(
    alice,
    "product",
    None,
    "Release notes",
    "# Release\n\nSearchable orchid detail.",
    request_id,
  )
  assert_false(created_again)
  assert_eq(retried.id, document.id)
  let page = store.search_documents_for_mcp(
    alice,
    "product",
    "orchid",
    None,
    20,
  )
  assert_true(page.results.any(hit => hit.document_id == document.id))
  assert_true(
    page.results
    .iter()
    .find_first(hit => hit.document_id == document.id)
    .unwrap().block_id
    is Some(_),
  )
  assert_true(store.read_document_for_mcp(alice, document.id) is Some(_))
  assert_true(store.read_document_for_mcp(bob, document.id) is None)
  let (saved, _) = store.append_document_for_mcp(
    alice,
    document.id,
    "## Follow-up\n\nOne more item.",
    1,
    "b".repeat(32),
  )
  assert_true(saved is Saved({ revision: 2, .. }))
  let (retried_write, _) = store.append_document_for_mcp(
    alice,
    document.id,
    "## Follow-up\n\nOne more item.",
    1,
    "b".repeat(32),
  )
  assert_true(retried_write is Saved({ revision: 2, .. }))
  let reused = try {
    store.append_document_for_mcp(
      alice,
      document.id,
      "Different input with the same key.",
      1,
      "b".repeat(32),
    )
    |> ignore
    false
  } catch {
    McpRequestConflict => true
    error => raise error
  }
  assert_true(reused)
  let (stale, _) = store.append_document_for_mcp(
    alice,
    document.id,
    "This must not overwrite.",
    1,
    "c".repeat(32),
  )
  assert_true(stale is Conflict({ revision: 2, .. }))
  let exported = store.read_document_for_mcp(alice, document.id).unwrap()
  assert_true(exported.stringify().contains("One more item."))
  assert_eq(
    store.search_documents_for_mcp(alice, "product", "One more item", None, 20).results
    .filter(hit => hit.document_id == document.id)
    .length(),
    1,
  )
}

///|
test "literal MCP search pages by scanned document and leaves legacy state untouched" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  for i in 0..<65 {
    store.db.execute(
      "INSERT INTO documents(id,space_id,title,summary,author_id) VALUES(?,'product','Fixture','',?)",
      [Text("a-fixture-" + i.to_string()), Text(alice.id)],
    )
    |> ignore
  }
  let first = store.search_documents_for_mcp(
    alice,
    "product",
    "early ideas",
    None,
    20,
  )
  assert_true(first.results.is_empty())
  assert_true(first.has_more)
  let second = store.search_documents_for_mcp(
    alice,
    "product",
    "early ideas",
    first.next_cursor,
    20,
  )
  assert_false(second.has_more)
  assert_true(second.next_cursor is None)
  assert_true(
    second.results
    is [{ document_id: "welcome", matched_in: "body", block_id: Some(_), .. }],
  )
  assert_true(
    store.db
    .query(
      "SELECT document_id FROM document_states WHERE document_id='welcome'",
      [],
    )
    .is_empty(),
  )
}
