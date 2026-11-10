///|
test "code conversion covers every physical piece of a reordered joined leaf" {
  let a = Session::new(client_id=948UL, initial={
    blocks: [
      @core.Block::paragraph("a", "before"),
      @core.Block::paragraph("b", "Middle"),
      Text("c", Paragraph, [{ text: "After\u2028tail", marks: [Bold], }]),
    ],
  }).unwrap()
  defer a.destroy()
  a.dispatch(MoveBlock("c", "a", true))
  a.dispatch(Replace(6, 7, ""))
  let joined = a.view().snapshot.document
  let expected = @core.State::new(joined)
    .unwrap()
    .apply(Select(0, 0))
    .apply(SetKind(CodeBlock("moonbit")))
    .snapshot().document
  a.dispatch_group([Select(0, 0), SetKind(CodeBlock("moonbit"))])
  assert_eq(a.view().snapshot.document, expected)
  let b = Session::join(client_id=949UL, a.export_update()).unwrap()
  defer b.destroy()
  assert_eq(b.view().snapshot.document, expected)
  a.dispatch(SetKind(Paragraph))
  exchange(a, b)
  assert_true(
    a.view().snapshot.document.leaves()[0].runs.all(run => run.marks.is_empty()),
  )
  a.dispatch(Undo)
  exchange(a, b)
  assert_eq(a.view().snapshot.document, expected)
}

///|
test "code insertion cannot retain hidden inline typing marks" {
  let session = Session::new(client_id=947UL, initial=@core.Document::empty()).unwrap()
  defer session.destroy()
  session.dispatch_group([
    ToggleMark(Bold),
    SetKind(CodeBlock("text")),
    Insert("literal source"),
    SetKind(Paragraph),
  ])
  assert_eq(session.view().snapshot.document.leaves()[0].runs, [
    { text: "literal source", marks: [], },
  ])
}

///|
test "code survives moved ranges undo language changes and reload" {
  for moved in [false, true] {
    let a = Session::new(client_id=941UL, initial={
      blocks: [
        @core.Block::paragraph("code", ""),
        @core.Block::paragraph("after", "After"),
      ],
    }).unwrap()
    defer a.destroy()
    if moved {
      a.dispatch(MoveBlock("after", "code", false))
    }
    let at = a.view().snapshot.document.offset_of({ block: "code", offset: 0, })
    a.dispatch_group([
      Select(at, at),
      SetKind(CodeBlock("moonbit")),
      Insert("fn main {\n\tprintln(\"中文😀\")  \n}\n\n"),
    ])
    let initial = a.view().snapshot.document
    let b = Session::join(client_id=942UL, a.export_update()).unwrap()
    defer b.destroy()
    assert_eq(b.view().snapshot.document, initial)
    assert_eq(a.required_schema(), 5)
    a.dispatch_group([Select(at + 10, at + 10), Insert("\n")])
    exchange(a, b)
    assert_eq(a.view().snapshot.document.leaves().length(), 2)
    assert_eq(a.view().snapshot.document.validate(), None)
    a.dispatch(Undo)
    exchange(a, b)
    assert_eq(a.view().snapshot.document, initial)
    a.dispatch_group([Select(at, at), SetKind(CodeBlock("javascript"))])
    exchange(a, b)
    a.dispatch(Undo)
    exchange(a, b)
    assert_eq(a.view().snapshot.document, initial)
    a.dispatch_group([Select(at, at), SetKind(Paragraph)])
    exchange(a, b)
    assert_eq(a.view().snapshot.document.validate(), None)
    a.dispatch(Undo)
    exchange(a, b)
    assert_eq(a.view().snapshot.document, initial)
  }
}

///|
test "multiline code clipboard matches pure projection in shared ranges" {
  let a = Session::new(client_id=943UL, initial={
    blocks: [@core.Block::paragraph("a", "beforeAFTER")],
  }).unwrap()
  defer a.destroy()
  let fragment : @core.Fragment = {
    version: 1,
    open_start: false,
    open_end: false,
    blocks: [
      Text("x", CodeBlock("json"), [{ text: "{\n  \"n\": 42\n}\n", marks: [], }]),
      @core.Block::paragraph("y", "After code"),
    ],
  }
  let before = a.view().snapshot.document
  let expected = @core.State::new(before, prefix="943")
    .unwrap()
    .apply(Select(6, 6))
    .apply(PasteFragment(fragment))
    .snapshot().document
  a.dispatch_group([Select(6, 6), PasteFragment(fragment)])
  assert_eq(a.view().snapshot.document, expected)
  assert_eq(a.view().snapshot.document.validate(), None)
  let b = Session::join(client_id=944UL, a.export_update()).unwrap()
  defer b.destroy()
  assert_eq(b.view().snapshot.document, expected)
  a.dispatch(Undo)
  exchange(a, b)
  assert_eq(a.view().snapshot.document, before)
}

///|
test "concurrent code edits language and move converge without losing Unicode" {
  let a = Session::new(client_id=945UL, initial={
    blocks: [
      Text("a", CodeBlock("typescript"), [
        { text: "const x = \"😀\";\n", marks: [], },
      ]),
      @core.Block::paragraph("b", "After"),
    ],
  }).unwrap()
  defer a.destroy()
  let b = Session::join(client_id=946UL, a.export_update()).unwrap()
  defer b.destroy()
  a.dispatch_group([Select(0, 0), Insert("// local\n")])
  b.dispatch_group([
    Select(0, 0),
    SetKind(CodeBlock("javascript")),
    MoveBlock("b", "a", false),
  ])
  exchange(a, b)
  assert_eq(a.view().snapshot.document, b.view().snapshot.document)
  assert_true(a.view().snapshot.document.plain_text().contains("😀"))
  assert_true(a.view().snapshot.document.plain_text().contains("// local"))
  a.dispatch(Undo)
  exchange(a, b)
  assert_false(a.view().snapshot.document.plain_text().contains("// local"))
  assert_true(a.view().snapshot.document.plain_text().contains("😀"))
}
