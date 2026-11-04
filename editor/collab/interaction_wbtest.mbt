///|
test "component command groups undo as one action without replacing CRDT state" {
  let (a, b) = pair()
  defer a.destroy()
  defer b.destroy()
  let initial = a.view().snapshot.document
  a.dispatch_group([Select(0, 5), Replace(0, 5, "New"), SetKind(Heading(2))])
  b.receive(a.export_update()).unwrap()
  assert_eq(b.view().snapshot.document, a.view().snapshot.document)
  assert_true(a.view().snapshot.document.plain_text().has_prefix("New"))
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, initial)
  b.receive(a.export_update()).unwrap()
  assert_eq(b.view().snapshot.document, initial)
}

///|
test "block menu duplication preserves rich runs and deleting a block preserves neighboring identities" {
  let (a, b) = pair()
  defer a.destroy()
  defer b.destroy()
  let initial = a.view().snapshot.document
  a.dispatch(DuplicateBlock("b"))
  let doc = a.view().snapshot.document
  let leaves = doc.leaves()
  assert_eq(leaves.length(), 4)
  assert_eq(leaves[1].kind, leaves[2].kind)
  assert_eq(leaves[1].runs, leaves[2].runs)
  assert_true(leaves[1].id != leaves[2].id)
  assert_eq(doc.quote_paths()[leaves[2].id], doc.quote_paths()["b"])
  b.receive(a.export_update()).unwrap()
  assert_eq(b.view().snapshot.document, doc)
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, initial)
  a.dispatch(DeleteBlock("a"))
  assert_eq(a.view().snapshot.document.leaves()[0].id, "b")
  assert_eq(a.view().snapshot.document.leaves()[0].kind, Heading(2))
  b.receive(a.export_update()).unwrap()
  assert_eq(b.view().snapshot.document, a.view().snapshot.document)
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, initial)
}

///|
test "deleting the sole rich quoted block leaves one empty paragraph and undoes atomically" {
  let a = Session::new(client_id=91UL, initial={
    blocks: [
      Quote("q", [Text("solo", Heading(1), [{ text: "Only", marks: [Bold], }])]),
    ],
  }).unwrap()
  defer a.destroy()
  let before = a.view().snapshot.document
  a.dispatch_group([DeleteBlock("solo")])
  assert_eq(a.view().snapshot.document.plain_text(), "")
  assert_eq(a.view().snapshot.document.blocks, [Text("solo", Paragraph, [])])
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, before)
}

///|
test "captured formatting ranges exclude concurrent insertion at either boundary" {
  let (a, b) = pair()
  defer a.destroy()
  defer b.destroy()
  a.dispatch(Select(0, 5))
  let (anchor, focus) = a.selection_range_anchors()
  b.dispatch(Select(0, 0))
  b.dispatch(Insert("Prefix "))
  a.receive(b.export_update()).unwrap()
  let selected = a.resolve_selection(anchor, focus).unwrap()
  assert_eq(a.view().snapshot.document.offset_of(selected.anchor), 7)
  assert_eq(a.view().snapshot.document.offset_of(selected.focus), 12)
}

///|
test "captured formatting range keeps trailing concurrent insertions outside" {
  let (a, b) = pair()
  defer a.destroy()
  defer b.destroy()
  a.dispatch(Select(0, 5))
  let (anchor, focus) = a.selection_range_anchors()
  b.dispatch(Select(5, 5))
  b.dispatch(Insert(" after"))
  a.receive(b.export_update()).unwrap()
  let selected = a.resolve_selection(anchor, focus).unwrap()
  assert_eq(a.view().snapshot.document.offset_of(selected.anchor), 0)
  assert_eq(a.view().snapshot.document.offset_of(selected.focus), 5)
}
