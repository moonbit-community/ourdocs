///|
test "block-start conversion preserves identity content collaboration and undo" {
  for kind in [@core.Heading(1), @core.Heading(2)] {
    let alice = Session::new(client_id=610UL, initial={
      blocks: [
        @core.Block::paragraph("before", "Before"),
        Text("h", kind, [{ text: "Keep", marks: [], }]),
      ],
    }).unwrap()
    defer alice.destroy()
    let bob = Session::join(client_id=611UL, alice.export_update()).unwrap()
    defer bob.destroy()
    let original = alice.view().snapshot.document
    alice.dispatch(Select(7, 7))
    alice.dispatch(Backspace)
    bob.receive(alice.export_update()).unwrap()
    assert_eq(alice.view().snapshot.document, bob.view().snapshot.document)
    assert_eq(alice.view().snapshot.document.leaves()[1].kind, Paragraph)
    assert_eq(alice.view().snapshot.document.leaves()[1].id, "h")
    alice.dispatch(Undo)
    assert_eq(alice.view().snapshot.document, original)
  }
}

///|
test "only the second Backspace on empty code reaches another replica and undo" {
  let doc : @core.Document = {
    blocks: [
      Text("code", CodeBlock("moonbit"), []),
      @core.Block::paragraph("next", "Keep"),
    ],
  }
  let a = Session::new(client_id=615UL, initial=doc).unwrap()
  defer a.destroy()
  let b = Session::join(client_id=616UL, a.export_update()).unwrap()
  defer b.destroy()
  let before = a.export_update()
  a.dispatch(Backspace)
  assert_eq(a.view().selected_empty_code, Some("code"))
  assert_eq(a.export_update(), before)
  assert_eq(b.view().selected_empty_code, None)
  a.dispatch(Backspace)
  b.receive(a.export_update()).unwrap()
  assert_eq(b.view().snapshot.document.blocks, [
    @core.Block::paragraph("next", "Keep"),
  ])
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, doc)
  assert_eq(a.view().selected_empty_code, None)
}

///|
test "divider boundary selection is local and only the second Backspace creates undoable deletion" {
  let doc : @core.Document = {
    blocks: [Text("rule", Divider, []), @core.Block::paragraph("after", "Keep")],
  }
  let a = Session::new(client_id=71UL, initial=doc).unwrap()
  let b = Session::join(client_id=72UL, a.export_update()).unwrap()
  a.dispatch(Select(2, 2))
  a.dispatch(Backspace)
  assert_eq(a.view().snapshot.document, doc)
  a.dispatch(Backspace)
  b.receive(a.export_update()).unwrap()
  assert_eq(a.view().snapshot.document, b.view().snapshot.document)
  assert_eq(a.view().snapshot.document.leaves().length(), 1)
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, doc)
}

///|
test "empty atomic followers and the selected atom delete as independent undo steps" {
  let image : @core.ImageAttributes = {
    attachment_id: "att-" + "a".repeat(32),
    alt: "Image",
    width_percent: 100,
    dimensions: None,
  }
  for kind in [@core.Divider, @core.Image(image)] {
    let doc : @core.Document = {
      blocks: [
        Text("atom", kind, []),
        @core.Block::paragraph("empty", ""),
        @core.Block::paragraph("after", "Keep"),
      ],
    }
    let a = Session::new(client_id=73UL, initial=doc).unwrap()
    let b = Session::join(client_id=74UL, a.export_update()).unwrap()
    defer a.destroy()
    defer b.destroy()
    a.dispatch(Select(2, 2))
    a.dispatch(Backspace)
    b.receive(a.export_update()).unwrap()
    let selected = a.view().snapshot
    assert_eq(selected.document.leaves().map(leaf => leaf.id), ["atom", "after"])
    assert_eq(selected.document, b.view().snapshot.document)
    assert_eq(selected.selection.anchor, { block: "atom", offset: 0, })
    assert_eq(selected.selection.focus, { block: "atom", offset: 1, })
    a.dispatch(Backspace)
    b.receive(a.export_update()).unwrap()
    assert_eq(a.view().snapshot.document.leaves().map(leaf => leaf.id), [
      "after",
    ])
    a.dispatch(Undo)
    assert_eq(a.view().snapshot.document, selected.document)
    assert_eq(a.view().snapshot.selection.focus.block, "atom")
    a.dispatch(Undo)
    assert_eq(a.view().snapshot.document, doc)
    assert_eq(a.view().snapshot.selection.focus, { block: "empty", offset: 0, })
    a.dispatch(Redo)
    assert_eq(a.view().snapshot.document, selected.document)
    a.dispatch(Redo)
    b.receive(a.export_update()).unwrap()
    assert_eq(a.view().snapshot.document, b.view().snapshot.document)
    assert_eq(a.view().snapshot.document.leaves().map(leaf => leaf.id), [
      "after",
    ])
  }
}
