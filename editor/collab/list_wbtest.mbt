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
test "Backspace joins adjacent list siblings regardless of later items" {
  for
    (with_child, after_kind) in [
      (false, Some(@core.NestedList(false, 1))),
      (true, Some(@core.NestedList(false, 1))),
      (false, Some(@core.BulletedList)),
      (true, Some(@core.BulletedList)),
      (false, None),
      (true, None),
    ] {
    let kind = @core.NestedList(false, 1)
    let child = @core.NestedList(false, 2)
    let blocks : Array[@core.Block] = [
      Text("root", BulletedList, [{ text: "Root", marks: [], }]),
      Text("before", kind, [{ text: "Before", marks: [], }]),
    ]
    if with_child {
      blocks.push(
        Text("before-child", child, [{ text: "First child", marks: [], }]),
      )
    }
    blocks.push(Text("current", kind, [{ text: "Current", marks: [Bold], }]))
    if after_kind is Some(after_kind) {
      blocks.append([
        Text("current-child", child, [{ text: "Second child", marks: [], }]),
        Text("after", after_kind, [{ text: "After", marks: [], }]),
      ])
    }
    let a = Session::new(client_id=613UL, initial={ blocks, }).unwrap()
    defer a.destroy()
    let b = Session::join(client_id=614UL, a.export_update()).unwrap()
    defer b.destroy()
    let initial = a.view().snapshot.document
    let at = initial.offset_of({ block: "current", offset: 0, })
    a.dispatch(Select(at, at))
    let planned = a.state.apply(Backspace).snapshot()
    a.dispatch(Backspace)
    let merged = a.view().snapshot
    assert_eq(merged, planned)
    if with_child {
      assert_eq(merged.document, initial)
      assert_eq(merged.selection.focus, { block: "current", offset: 0, })
      assert_false(a.view().can_undo)
      continue
    }
    let leaves = merged.document.leaves()
    assert_eq(
      leaves.map(leaf => leaf.id),
      initial.leaves().filter(leaf => leaf.id != "current").map(leaf => leaf.id),
    )
    assert_eq(leaves[1].text, "BeforeCurrent")
    assert_eq(leaves[1].runs[1].marks, [Bold])
    if after_kind is Some(after_kind) {
      assert_eq(leaves[2].kind, child)
      assert_eq(leaves.last().unwrap().kind, after_kind)
    }
    assert_eq(merged.selection.focus, { block: "before", offset: 6, })
    exchange(a, b)
    assert_eq(b.view().snapshot.document, merged.document)
    a.dispatch(Undo)
    exchange(a, b)
    assert_eq(a.view().snapshot.document, initial)
    assert_eq(b.view().snapshot.document, initial)
    a.dispatch(Redo)
    exchange(a, b)
    assert_eq(a.view().snapshot.document, merged.document)
    assert_eq(b.view().snapshot.document, merged.document)
  }
}

///|
test "Backspace converts the last empty list item in place before deleting it" {
  for kind in [@core.BulletedList, NestedList(true, 1), Todo(false, 1)] {
    let a = Session::new(client_id=619UL, initial={
      blocks: [
        Text("before", BulletedList, [{ text: "Before", marks: [], }]),
        Text("empty", kind, []),
        @core.Block::paragraph("after", "After"),
      ],
    }).unwrap()
    defer a.destroy()
    let initial = a.view().snapshot.document
    a.dispatch(Select(7, 7))
    a.dispatch(Backspace)
    let changed = a.view().snapshot
    let paragraph = @core.Block::paragraph("empty", "")
    let replacement = if kind.list_depth() == 0 {
      paragraph
    } else {
      @core.Quote(@core.list_content_id("before"), [paragraph])
    }
    assert_eq(changed.document.blocks, [
      initial.blocks[0],
      replacement,
      initial.blocks[2],
    ])
    assert_eq(changed.selection.focus, { block: "empty", offset: 0, })
    a.dispatch(Backspace)
    assert_eq(a.view().snapshot.document.blocks, [
      initial.blocks[0],
      initial.blocks[2],
    ])
    assert_eq(a.view().snapshot.selection.focus, { block: "before", offset: 6, })
    a.dispatch(Undo)
    assert_eq(a.view().snapshot.document, changed.document)
    a.dispatch(Undo)
    assert_eq(a.view().snapshot.document, initial)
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
