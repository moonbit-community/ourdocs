///|
test "stored text ranges survive block moves and reloads" {
  let (a, b) = pair()
  defer a.destroy()
  defer b.destroy()
  let (anchor, focus) = a.selection_range_anchors(start=7, end=10)
  assert_eq(
    a.resolve_text_range(anchor, focus).map(range => range.text),
    Some("orl"),
  )
  a.dispatch(MoveBlock("b", "a", false))
  b.receive(a.export_update()).unwrap()
  let reloaded = Session::join(client_id=965UL, b.export_update()).unwrap()
  defer reloaded.destroy()
  guard reloaded.resolve_text_range(anchor, focus) is Some(range) else {
    fail("The range should follow its text")
  }
  assert_eq(
    (range.block, range.start, range.end, range.text),
    ("b", 1, 4, "orl"),
  )
}

///|
test "stored text ranges reject tombstoned boundaries with concurrent insertions" {
  let (a, b) = pair()
  defer a.destroy()
  defer b.destroy()
  let (anchor, focus) = a.selection_range_anchors(start=1, end=4)
  assert_true(a.resolve_text_range(anchor, focus) is Some(_))
  a.dispatch(Replace(1, 4, ""))
  b.dispatch(Replace(2, 2, "new"))
  exchange(a, b)
  assert_true(a.resolve_text_range(anchor, focus) is None)
  assert_true(b.resolve_text_range(anchor, focus) is None)
  let reloaded = Session::join(client_id=968UL, b.export_update()).unwrap()
  defer reloaded.destroy()
  assert_true(reloaded.resolve_text_range(anchor, focus) is None)
}

///|
test "stored text ranges reject a replaced boundary even when the text matches" {
  let (session, peer) = pair()
  defer session.destroy()
  defer peer.destroy()
  let (anchor, focus) = session.selection_range_anchors(start=1, end=4)
  let before = session.resolve_text_range(anchor, focus).unwrap().text
  session.dispatch(Replace(1, 2, ""))
  session.dispatch(Replace(1, 1, before[:1].to_owned()))
  let (new_anchor, new_focus) = session.selection_range_anchors(start=1, end=4)
  assert_eq(
    session.resolve_text_range(new_anchor, new_focus).map(range => range.text),
    Some(before),
  )
  assert_true(session.resolve_text_range(anchor, focus) is None)
}
