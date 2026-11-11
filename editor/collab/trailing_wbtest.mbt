///|
test "trailing paragraph survives reordered storage remote edits undo and reload" {
  for quoted in [false, true] {
    for moved in [false, true] {
      let code : @core.Block = Text("code", CodeBlock("moonbit"), [
        { text: "fn main {\n  println(\"中文😀\")\n}\n", marks: [], },
      ])
      let a = Session::new(client_id=10021UL, initial={
        blocks: [
          @core.Block::paragraph("first", "Before"),
          if quoted {
            Quote("q", [code])
          } else {
            code
          },
        ],
      }).unwrap()
      defer a.destroy()
      if moved {
        a.dispatch(MoveBlock("first", "code", true))
        a.dispatch(MoveBlock("first", "code", false))
      }
      a.clear_history().unwrap()
      let before = a.view().snapshot.document
      let b = Session::join(client_id=10022UL, a.export_update()).unwrap()
      defer b.destroy()
      a.dispatch(EnsureTrailingParagraph)
      let expected = @core.State::new(before, prefix="10021")
        .unwrap()
        .apply(EnsureTrailingParagraph)
        .snapshot()
      assert_eq(a.view().snapshot, expected)
      let created = expected.selection.focus.block
      b.dispatch_group([Select(0, 0), Insert("Remote ")])
      exchange(a, b)
      let concurrent = a.view().snapshot.document
      assert_eq(concurrent, b.view().snapshot.document)
      assert_eq(concurrent.quote_paths()[created], [])
      a.dispatch(EnsureTrailingParagraph)
      a.dispatch(Undo)
      exchange(a, b)
      assert_false(a.view().snapshot.document.has_trailing_paragraph())
      assert_eq(a.view().snapshot.document.leaves()[0].text, "Remote Before")
      a.dispatch(Redo)
      exchange(a, b)
      assert_eq(a.view().snapshot.document, concurrent)
      let reloaded = Session::join(client_id=10023UL, a.export_update()).unwrap()
      defer reloaded.destroy()
      assert_eq(reloaded.view().snapshot.document, concurrent)
      assert_eq(concurrent.validate(), None)
    }
  }
}

///|
test "focusing existing trailing paragraph emits no update or undo item" {
  let a = Session::new(client_id=10024UL, initial=@core.Document::empty()).unwrap()
  defer a.destroy()
  let before = a.state_vector()
  a.dispatch(EnsureTrailingParagraph)
  assert_eq(a.state_vector(), before)
  assert_false(a.view().can_undo)
  a.dispatch(Insert("text"))
  a.dispatch(EnsureTrailingParagraph)
  let inserted = a.view().snapshot.document
  let vector = a.state_vector()
  a.dispatch(EnsureTrailingParagraph)
  assert_eq(a.state_vector(), vector)
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document.plain_text(), "text")
  a.dispatch(Redo)
  assert_eq(a.view().snapshot.document, inserted)
}
