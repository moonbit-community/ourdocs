///|
test "level four headings retain their type beside lists through collaboration and reload" {
  let initial : @core.Document = {
    blocks: [
      Text("h", Heading(4), [{ text: "Detail", marks: [Bold], }]),
      Text("list", BulletedList, [{ text: "Bullet", marks: [], }]),
    ],
  }
  let alice = Session::new(client_id=1901UL, initial~).unwrap()
  defer alice.destroy()
  assert_eq(alice.required_schema(), 10)
  let bob = Session::join(client_id=1902UL, alice.export_update()).unwrap()
  defer bob.destroy()
  assert_eq(bob.view().snapshot.document, initial)
  alice.dispatch(SetKind(Heading(2)))
  exchange(alice, bob)
  assert_eq(bob.view().snapshot.document.leaves()[0].kind, @core.Heading(2))
  alice.dispatch(Undo)
  exchange(alice, bob)
  assert_eq(bob.view().snapshot.document, initial)
  let reloaded = Session::join(client_id=1903UL, alice.export_update()).unwrap()
  defer reloaded.destroy()
  assert_eq(reloaded.view().snapshot.document, initial)
}

///|
test "moving folded sections preserves subtree identity and undoes together on both replicas" {
  let heading : @core.Block = Text("first", Heading(2), [
    { text: "First", marks: [Bold], },
  ])
  let with_table = @core.State::new({
      blocks: [@core.Block::paragraph("seed", "")],
    })
    .unwrap()
    .apply(InsertTable("seed", true))
    .snapshot().document
  let table = with_table.blocks[1]
  let nested : @core.Block = Quote("quote", [table])
  let subheading : @core.Block = Text("sub", Heading(3), [])
  let second : @core.Block = Text("second", Heading(2), [])
  let next : @core.Block = Text("boundary", Heading(1), [])
  let tail : @core.Block = Text("end", NumberedList, [
    { text: "End", marks: [], },
  ])
  let original : @core.Document = {
    blocks: [heading, subheading, nested, second, tail, next],
  }
  let a = Session::new(client_id=982UL, initial=original).unwrap()
  let b = Session::join(client_id=983UL, a.export_update()).unwrap()
  defer a.destroy()
  defer b.destroy()
  let original = a.view().snapshot.document
  assert_eq(original.heading_section("first").map(block => block.id()), [
    "first", "sub", "quote",
  ])
  assert_eq(original.heading_section("second").map(block => block.id()), [
    "second", "end",
  ])
  assert_false(
    a.would_move_block(MoveHeadingSectionTo("first", Before("second"))),
  )
  assert_false(
    a.would_move_block(MoveHeadingSectionTo("first", Before(table.id()))),
  )
  let command : @core.Command = MoveHeadingSectionTo(
    "first",
    AfterHeadingSection("second"),
  )
  assert_true(a.would_move_block(command))
  assert_eq(a.view().snapshot.document, original)
  a.dispatch(command)
  exchange(a, b)
  let moved = a.view().snapshot.document
  assert_eq(moved.blocks.map(block => block.id()), [
    "second", "end", "first", "sub", "quote", "boundary",
  ])
  assert_eq(moved.heading_section("first"), original.heading_section("first"))
  assert_eq(b.view().snapshot.document, moved)
  a.dispatch(Undo)
  exchange(a, b)
  assert_eq(a.view().snapshot.document, original)
  assert_eq(b.view().snapshot.document, original)
  a.dispatch(Redo)
  exchange(a, b)
  assert_eq(b.view().snapshot.document, moved)
}
