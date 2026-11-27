///|
test "list continuation round trips through physical and moved shared ranges" {
  for ordered in [false, true] {
    for kind in [@core.BulletedList, @core.NumberedList] {
      let a = Session::new(client_id=601UL, initial={
        blocks: [
          Text("a", kind, [{ text: "Alpha", marks: [Bold], }]),
          Text("b", kind, [{ text: "Bravo", marks: [], }]),
        ],
      }).unwrap()
      defer a.destroy()
      if ordered {
        a.dispatch(MoveBlock("b", "a", false))
      }
      let initial = a.view().snapshot.document
      let b = Session::join(client_id=602UL, a.export_update()).unwrap()
      defer b.destroy()
      a.dispatch_group([Select(2, 2), Insert("\n")])
      assert_eq(a.view().snapshot.document.leaves().map(leaf => leaf.kind), [
        kind, kind, kind,
      ])
      b.receive(a.export_update()).unwrap()
      assert_eq(a.view().snapshot.document, b.view().snapshot.document)
      a.dispatch(Undo)
      assert_eq(a.view().snapshot.document, initial)
      a.dispatch_group([Select(0, 0), Insert("\n")])
      a.dispatch(Select(0, 0))
      let empty_first = a.view().snapshot.document
      a.dispatch(Insert("\n"))
      let continued = a.view().snapshot
      assert_eq(continued.document.leaves().map(leaf => leaf.kind), [
        kind, kind, kind, kind,
      ])
      assert_eq(
        continued.document.plain_text(),
        "\n" + empty_first.plain_text(),
      )
      assert_eq(
        continued.selection.focus.block,
        continued.document.leaves()[1].id,
      )
      assert_eq(a.required_schema(), 3)
      b.receive(a.export_update()).unwrap()
      assert_eq(a.view().snapshot.document, b.view().snapshot.document)
      a.dispatch(Undo)
      b.receive(a.export_update()).unwrap()
      assert_eq(a.view().snapshot.document, empty_first)
      assert_eq(a.view().snapshot.document, b.view().snapshot.document)
    }
  }
}

///|
test "concurrent list conversion edits and reordering converge with local undo" {
  for (first, second) in [(701UL, 702UL), (702UL, 701UL)] {
    let a = Session::new(client_id=first, initial={
      blocks: [
        @core.Block::paragraph("a", "Alpha"),
        @core.Block::paragraph("b", "Bravo"),
      ],
    }).unwrap()
    defer a.destroy()
    let b = Session::join(client_id=second, a.export_update()).unwrap()
    defer b.destroy()
    a.dispatch_group([Select(0, 11), SetKind(NumberedList)])
    b.dispatch_group([
      Select(0, 0),
      Insert("Remote "),
      MoveBlock("b", "a", false),
    ])
    exchange(a, b)
    assert_eq(a.view().snapshot.document.leaves().map(leaf => leaf.kind), [
      @core.NumberedList,
      @core.NumberedList,
    ])
    assert_eq(a.view().snapshot.document.plain_text(), "Bravo\nRemote Alpha")
    a.dispatch(Undo)
    b.receive(a.export_update()).unwrap()
    assert_eq(a.view().snapshot.document.leaves().map(leaf => leaf.kind), [
      @core.Paragraph,
      @core.Paragraph,
    ])
    assert_eq(a.view().snapshot.document.plain_text(), "Bravo\nRemote Alpha")
    assert_eq(a.view().snapshot.document, b.view().snapshot.document)
  }
}
