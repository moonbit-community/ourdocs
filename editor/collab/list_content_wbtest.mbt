///|
test "list content stays attached through editing sync and undo" {
  let a = Session::new(client_id=1101UL, initial={
    blocks: [
      Text("item", BulletedList, [{ text: "Owner", marks: [], }]),
      Text("next", BulletedList, []),
    ],
  }).unwrap()
  defer a.destroy()
  let b = Session::join(client_id=1102UL, a.export_update()).unwrap()
  defer b.destroy()
  let content = @core.list_content_id("item")
  a.dispatch(ModifiedEnter)
  let body = a.view().snapshot.selection.focus.block
  assert_eq(a.view().snapshot.document.quote_paths()[body], [content])
  a.dispatch(Select(0, 0))
  a.dispatch(ModifiedEnter)
  assert_eq(a.view().snapshot.selection.focus.block, body)
  a.dispatch(InsertTable(body, true))
  let table = a.view().snapshot.document
    .table_definitions()
    .keys()
    .next()
    .unwrap()
  a.dispatch(SubmitTableCell)
  assert_eq(
    a.view().snapshot.document
    .table_location(a.view().snapshot.selection.focus.block)
    .unwrap().0,
    table,
  )
  let before = a.view().snapshot.document
  let at = before.offset_of({ block: body, offset: 0, })
  a.dispatch(Select(at, at))
  a.dispatch(ModifiedEnter)
  exchange(a, b)
  let exited = a.view().snapshot
  assert_eq(exited.document.blocks.map(block => block.id()), [
    "item",
    content,
    exited.selection.focus.block,
    "next",
  ])
  assert_eq(
    exited.document.block_leaves(exited.selection.focus.block)[0].kind,
    BulletedList,
  )
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, before)
  a.dispatch(DeleteBlock(table))
  a.dispatch(DeleteBlock(body))
  exchange(a, b)
  assert_eq(a.view().snapshot.document.block(content), None)
  assert_eq(a.view().snapshot.selection.focus.block, "item")
  a.dispatch(Undo)
  assert_true(a.view().snapshot.document.block(content) is Some(_))
  let reload = Session::join(client_id=1103UL, a.export_update()).unwrap()
  defer reload.destroy()
  assert_eq(reload.view().snapshot.document, a.view().snapshot.document)
}

///|
test "concurrent list content creation projects a single container" {
  let a = Session::new(client_id=1104UL, initial={
    blocks: [Text("item", BulletedList, [])],
  }).unwrap()
  defer a.destroy()
  let b = Session::join(client_id=1105UL, a.export_update()).unwrap()
  defer b.destroy()
  a.dispatch(ModifiedEnter)
  b.dispatch(ModifiedEnter)
  a.dispatch(Insert("Left"))
  b.dispatch(Insert("Right"))
  exchange(a, b)
  let doc = a.view().snapshot.document
  assert_eq(doc.blocks.map(block => block.id()), [
    "item",
    @core.list_content_id("item"),
  ])
  assert_true(
    doc.plain_text().contains("Left") && doc.plain_text().contains("Right"),
  )
}

///|
test "list content follows its owner when it moves or is copied" {
  let a = Session::new(client_id=1106UL, initial={
    blocks: [
      Text("item", NumberedList, [{ text: "Owner", marks: [], }]),
      Quote("destination", [@core.Block::paragraph("target", "Target")]),
      @core.Block::paragraph("paste", ""),
    ],
  }).unwrap()
  defer a.destroy()
  a.dispatch(ModifiedEnter)
  a.dispatch(Insert("Details"))
  let content = @core.list_content_id("item")
  a.dispatch(MoveBlockTo("item", After("target")))
  let moved = a.view().snapshot.document
  assert_eq(moved.quote_paths()[a.view().snapshot.selection.focus.block], [
    "destination", content,
  ])
  a.dispatch(DuplicateBlock("item"))
  let copy = a.view().snapshot.selection.focus.block
  assert_true(copy != "item")
  let copied = a.view().snapshot.document
  let copied_content = @core.list_content_id(copy)
  assert_eq(copied.block_leaves(copied_content)[0].text, "Details")
  let from = copied.offset_of({ block: copy, offset: 0, })
  let details = copied.block_leaves(copied_content)[0]
  a.dispatch(Select(from, details.start + details.text.length()))
  let fragment = a.view().snapshot.fragment().unwrap()
  let at = copied.offset_of({ block: "paste", offset: 0, })
  a.dispatch(Select(at, at))
  a.dispatch(PasteFragment(fragment))
  let pasted = a.view().snapshot.document
  assert_eq(
    pasted.block_leaves(@core.list_content_id("paste"))[0].text,
    "Details",
  )
  assert_eq(pasted.validate(), None)
}

///|
test "only the last direct block overrides the code exit shortcut" {
  let content = @core.list_content_id("item")
  let a = Session::new(client_id=1107UL, initial={
    blocks: [
      Text("item", BulletedList, [{ text: "Owner", marks: [], }]),
      Quote(content, [
        Text("first", CodeBlock("text"), []),
        Quote("nested", [Text("nested-code", CodeBlock("text"), [])]),
        Text("last", CodeBlock("text"), []),
      ]),
    ],
  }).unwrap()
  defer a.destroy()
  for
    (code, command, path) in [
      ("first", @core.Command::ModifiedEnter, [content]),
      ("nested-code", @core.Command::ExitCode, [content, "nested"]),
      ("last", @core.Command::ModifiedEnter, []),
    ] {
    let doc = a.view().snapshot.document
    let at = doc.offset_of({ block: code, offset: 0, })
    a.dispatch(Select(at, at))
    a.dispatch(command)
    let next = a.view().snapshot
    assert_eq(next.document.quote_paths()[next.selection.focus.block], path)
    assert_eq(
      next.document.block_leaves(next.selection.focus.block)[0].kind,
      if path.is_empty() {
        BulletedList
      } else {
        Paragraph
      },
    )
  }
}
