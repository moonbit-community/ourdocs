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
test "empty inline code is local and leaves neighboring text intact" {
  let initial : @core.Document = {
    blocks: [
      Text("line", Paragraph, [
        { text: "L", marks: [], },
        { text: "x", marks: [Code], },
        { text: "R", marks: [], },
      ]),
    ],
  }
  let a = Session::new(client_id=522UL, initial~).unwrap()
  defer a.destroy()
  let b = Session::join(client_id=523UL, a.export_update()).unwrap()
  defer b.destroy()
  a.dispatch(SelectInlineCodeBoundary(2, true))
  a.dispatch(Backspace)
  assert_true(a.view().empty_inline_code_side is Some(Inside))
  assert_eq(a.view().empty_inline_code_points, [{ block: "line", offset: 1, }])
  b.receive(a.export_update()).unwrap()
  assert_eq(b.view().empty_inline_code_points, [])
  assert_eq(b.view().snapshot.document.plain_text(), "LR")
  a.dispatch(SelectEmptyInlineCode(1, Before))
  assert_false(a.view().snapshot.marks.contains(Code))
  a.dispatch(Select(0, 0))
  assert_true(a.view().empty_inline_code_side is None)
  assert_eq(a.view().empty_inline_code_points, [{ block: "line", offset: 1, }])
  b.dispatch(Select(0, 0))
  b.dispatch(Insert("P"))
  a.receive(b.export_update()).unwrap()
  assert_eq(a.view().empty_inline_code_points, [{ block: "line", offset: 2, }])
  let before_removal = a.export_update()
  a.dispatch(SelectEmptyInlineCode(2, After))
  a.dispatch(Backspace)
  assert_true(a.view().empty_inline_code_side is Some(Inside))
  a.dispatch(Backspace)
  assert_true(a.view().empty_inline_code_side is Some(Selected))
  a.dispatch(Backspace)
  assert_eq(a.view().empty_inline_code_points, [])
  assert_false(a.view().snapshot.marks.contains(Code))
  assert_eq(a.export_update(), before_removal)
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document.plain_text(), "PLxR")
  assert_eq(a.view().snapshot.document.leaves()[0].runs[1].marks, [Code])

  a.dispatch(Select(0, 3))
  a.dispatch(Backspace)
  assert_eq(a.view().empty_inline_code_points, [])
  assert_false(a.view().snapshot.marks.contains(Code))
  assert_eq(a.view().snapshot.document.plain_text(), "R")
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
  assert_eq(a.view().snapshot.document.blocks, [
    Quote("q", [Text("solo", Paragraph, [])]),
  ])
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

///|
test "link anchors resolve delivered boundary edits after rich block replacement" {
  for
    (first, second) in [
      (1UL, 2UL),
      (2UL, 1UL),
      (9007190664806523UL, 4294967419UL),
      (4294967419UL, 9007190664806523UL),
    ] {
    let a = Session::new(client_id=first, initial={
      blocks: [@core.Block::paragraph("original", "Alpha beta")],
    }).unwrap()
    let b = Session::join(client_id=second, a.export_update()).unwrap()
    defer a.destroy()
    defer b.destroy()
    a.dispatch_group([Select(0, 5), ToggleMark(Bold), SetKind(Heading(2))])
    a.dispatch(DuplicateBlock("original"))
    a.dispatch(DeleteBlock("original"))
    a.dispatch(Replace(0, 10, "Alpha beta"))
    b.receive(a.export_update()).unwrap()
    let (anchor, focus) = a.selection_range_anchors(start=0, end=5)
    b.dispatch_group([Select(0, 0), Insert("Remote ")])
    // Until delivery, resolving against Alice correctly returns the old range.
    let before = a.resolve_selection(anchor, focus).unwrap()
    assert_eq(a.view().snapshot.document.offset_of(before.anchor), 0)
    assert_eq(a.view().snapshot.document.offset_of(before.focus), 5)
    a.receive(b.export_update()).unwrap()
    let document = a.view().snapshot.document
    let selected = a.resolve_selection(anchor, focus).unwrap()
    let start = document.offset_of(selected.anchor)
    let end = document.offset_of(selected.focus)
    assert_eq((start, end), (7, 12))
    a.dispatch_group([
      Select(start, end),
      RemoveLink,
      ToggleMark(Link("https://example.com/relative")),
    ])
    b.receive(a.export_update()).unwrap()
    let linked = a.view().snapshot.document.leaves()[0].runs
      .filter(run => run.marks.contains(Link("https://example.com/relative")))
      .map(run => run.text)
      .join("")
    assert_eq(linked, "Alpha")
    assert_eq(a.view().snapshot.document, b.view().snapshot.document)
  }
}
