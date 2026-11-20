///|
test "moving formatted text and a mention syncs as one undo item" {
  let mention : @core.Mention = {
    id: "0123456789abcdef0123456789abcdef",
    user_id: "ada",
    name: "Ada",
  }
  let initial : @core.Document = {
    blocks: [
      Text("source", Paragraph, [
        { text: "See ", marks: [], },
        { text: "@Ada", marks: [Mention(mention)], },
        { text: " now", marks: [Bold], },
      ]),
      @core.Block::paragraph("target", "Go."),
    ],
  }
  let a = Session::new(client_id=751UL, initial~).unwrap()
  let b = Session::join(client_id=752UL, a.export_update()).unwrap()
  a.dispatch(Select(12, 4))
  let original = a.view().snapshot
  let target = initial.offset_of({ block: "target", offset: 2, })
  a.dispatch(MoveText(12, 4, target))
  exchange(a, b)
  let moved = a.view().snapshot
  assert_eq(moved.document.plain_text(), "See \nGo@Ada now.")
  assert_eq(moved.document.mentions(), [mention])
  assert_eq(moved.document.leaves()[1].runs[2].marks, [@core.Bold])
  assert_eq(moved.selection.focus, { block: "target", offset: 10, })
  a.dispatch(Undo)
  exchange(a, b)
  assert_eq(a.view().snapshot.document, original.document)
  assert_eq(a.view().snapshot.selection, original.selection)
  a.dispatch(Redo)
  exchange(a, b)
  assert_eq(a.view().snapshot.document, moved.document)
  a.destroy()
  b.destroy()
}

///|
test "moving a range with a paragraph boundary keeps its text and marks" {
  let initial : @core.Document = {
    blocks: [
      Text("a", Paragraph, [
        { text: "Alpha ", marks: [], },
        { text: "beta", marks: [Code], },
      ]),
      Text("b", Paragraph, [{ text: "Gamma delta", marks: [Italic], }]),
      Quote("quote", [@core.Block::paragraph("c", "Target line")]),
    ],
  }
  let session = Session::new(client_id=753UL, initial~).unwrap()
  let target = initial.offset_of({ block: "c", offset: 7, })
  let command = @core.MoveText(6, 16, target)
  let expected = @core.State::new(initial, prefix="753")
    .unwrap()
    .apply(command)
    .snapshot()
  session.dispatch(command)
  let actual = session.view().snapshot
  assert_eq(
    actual.document.plain_text(),
    "Alpha  delta\nTarget beta\nGammaline",
  )
  assert_eq(actual.document, expected.document)
  assert_eq(actual.document.leaves()[1].runs[1].marks, [@core.Code])
  assert_eq(actual.document.leaves()[2].runs[0].marks, [@core.Italic])
  assert_eq(actual.document.validate(), None)
  session.dispatch(Undo)
  assert_eq(session.view().snapshot.document, initial)
  session.destroy()
}

///|
test "a drop into the source or a structural selection cannot delete text" {
  let state = @core.State::new({
    blocks: [
      @core.Block::paragraph("a", "Alpha"),
      Text("divider", Divider, []),
      @core.Block::paragraph("b", "Beta"),
      Text("code", CodeBlock("text"), [{ text: "Source", marks: [], }]),
    ],
  }).unwrap()
  for
    command in [
      @core.MoveText(0, 4, 4),
      @core.MoveText(0, 4, 7),
      @core.MoveText(0, 4, 16),
      @core.MoveText(2, 9, 10),
      @core.MoveText(0, 4, 100),
    ] {
    let next = state.apply(command)
    assert_eq(next.snapshot(), state.snapshot())
    assert_true(next.operations().is_empty())
  }
}

///|
test "moving text rebases a nearby empty inline code in the destination" {
  let initial : @core.Document = {
    blocks: [
      @core.Block::paragraph("source", "Move"),
      @core.Block::paragraph("target", "Here"),
    ],
  }
  let state = @core.State::new(initial)
    .unwrap()
    .open_empty_inline_code({ block: "target", offset: 2, }, [])
  let moved = state.apply(MoveText(0, 4, 6))
  assert_eq(moved.snapshot().document.plain_text(), "\nHMoveere")
  assert_eq(moved.empty_inline_code_points(), [{ block: "target", offset: 6, }])
}

///|
test "text can move into an empty table cell and undo keeps the table" {
  let session = Session::new(client_id=754UL, initial={
    blocks: [@core.Block::paragraph("source", "Move this")],
  }).unwrap()
  session.dispatch(InsertTable("source", true))
  let before = session.view().snapshot.document
  let cell = before.leaves()[1]
  let location = before.table_location(cell.id)
  assert_true(location is Some(_))
  session.dispatch(Select(0, 4))
  session.dispatch(MoveText(0, 4, cell.start))
  let moved = session.view().snapshot.document
  assert_eq(moved.leaves()[0].text, " this")
  assert_eq(moved.leaves()[1].text, "Move")
  assert_eq(moved.table_location(moved.leaves()[1].id), location)
  session.dispatch(Undo)
  assert_eq(session.view().snapshot.document, before)
  session.destroy()
}
