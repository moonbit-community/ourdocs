///|
test "space search orders matching documents by priority and modification time before limiting results" {
  let store = Store::open(":memory:")
  defer store.close()
  store.seed_for_test()
  let (alice, _) = store.login("alice", "Ourdocs123!").unwrap()
  let query = "search chronology"
  fn add(
    id : String,
    title : String,
    body : Array[String],
    updated_at : String,
  ) -> Unit raise {
    store.seed_document(
      id,
      "product",
      alice.id,
      title,
      "",
      body,
      rich_documents=false,
    )
    store.db.execute("UPDATE documents SET updated_at=? WHERE id=?", [
      Text(updated_at),
      Text(id),
    ])
    |> ignore
  }
  let newest_title = "2026-12-01T10:30:00Z"
  add("z-title-new", query, [query, query], newest_title)
  add("a-title-old", query, [], "2026-12-01T10:29:00Z")
  for id in ["z-body", "a-body"] {
    add(id, "A body match", [query], "2026-12-02T10:00:00Z")
  }
  add("recent-comment", "A comment match", [], "2026-12-03T10:00:00Z")
  store.insert_comment_thread("search-thread", "recent-comment", "", "", "", 0)
  store.insert_comment_message(
    "search-message",
    "search-thread",
    alice.id,
    "search-request",
    query,
  )
  let hits = store.search_documents(alice, "product", query)
  assert_eq(hits.map(hit => hit.id), [
    "z-title-new", "a-title-old", "a-body", "z-body", "recent-comment",
  ])
  assert_eq(hits[0].updated_at, newest_title)
  assert_eq(hits[0].blocks.length(), 2)
  assert_eq(hits[4].comment.unwrap().thread, "search-thread")

  // Older title matches still precede all body and comment matches.
  for index in 0..<20 {
    add("extra-\{index}", query, [], "2026-11-30T10:00:00Z")
  }
  let top = store.search_documents(alice, "product", query)
  assert_eq(top.length(), 20)
  assert_eq(top[:2].map(hit => hit.id), ["z-title-new", "a-title-old"])
  assert_true(top.iter().all(hit => hit.title == query))
}
