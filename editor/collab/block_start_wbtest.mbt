///|
test "block-start conversion preserves identity content collaboration and undo" {
  for kind in [@core.Heading(1), @core.CodeBlock("moonbit")] {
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
