///|
fn assert_projection_matches_full_parse(session : Session) -> Unit raise {
  let store = session.store
  guard store.entry_cache is Some(cached) else {
    fail("session should have projected the current text")
  }
  store.entry_cache = None
  let parsed = entries(store)
  assert_eq(
    cached.map(entry => (entry.id, entry.marker, entry.kind, entry.runs)),
    parsed.map(entry => (entry.id, entry.marker, entry.kind, entry.runs)),
  )
  assert_eq(session.view().snapshot.document, store.document())
  store.entry_cache = Some(cached)
}

///|
test "range projection matches a full parse after edits undo redo and remote updates" {
  let (a, b) = pair()
  a.index_text()
  b.index_text()
  defer a.destroy()
  defer b.destroy()
  a.dispatch(Replace(2, 2, "🌙more"))
  assert_projection_matches_full_parse(a)
  exchange(a, b)
  assert_projection_matches_full_parse(b)
  b.dispatch(Replace(1, 3, "H"))
  a.dispatch(Replace(0, 0, "A"))
  exchange(a, b)
  assert_projection_matches_full_parse(a)
  assert_projection_matches_full_parse(b)
  a.dispatch(Undo)
  exchange(a, b)
  assert_projection_matches_full_parse(a)
  assert_projection_matches_full_parse(b)
  a.dispatch(Redo)
  exchange(a, b)
  assert_projection_matches_full_parse(a)
  assert_projection_matches_full_parse(b)
  a.dispatch(Select(2, 2))
  a.dispatch(Insert("\n"))
  a.dispatch(ToggleMark(Bold))
  a.dispatch(Insert("formatted"))
  exchange(a, b)
  assert_projection_matches_full_parse(a)
  assert_projection_matches_full_parse(b)
}
