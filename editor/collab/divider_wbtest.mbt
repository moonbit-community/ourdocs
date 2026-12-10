///|
test "concurrent divider fallback preserves suffix text on cross-block replacement" {
  let a = Session::new(client_id=983UL, initial={
    blocks: [
      @core.Block::paragraph("a", "before"),
      @core.Block::paragraph("d", ""),
    ],
  }).unwrap()
  defer a.destroy()
  let b = Session::join(client_id=984UL, a.export_update()).unwrap()
  defer b.destroy()
  a.dispatch_group([Select(7, 7), InsertDivider])
  b.dispatch_group([Select(7, 7), Insert("retained peer text")])
  exchange(a, b)
  let doc = a.view().snapshot.document
  let at = doc.offset_of({ block: "d", offset: 0, })
  let expected = @core.State::new(doc, prefix="983")
    .unwrap()
    .apply(Replace(0, at, "prefix"))
    .snapshot().document
  a.dispatch(Replace(0, at, "prefix"))
  exchange(a, b)
  assert_eq(a.view().snapshot.document, expected)
}

///|
test "divider insertion at empty and populated list roots preserves descendants" {
  for text in ["", "parent"] {
    let initial : @core.Document = {
      blocks: [
        Text(
          "a",
          BulletedList,
          if text.is_empty() {
            []
          } else {
            [{ text, marks: [], }]
          },
        ),
        Text("b", NestedList(false, 1), [{ text: "child", marks: [], }]),
        @core.Block::paragraph("c", "after"),
      ],
    }
    let a = Session::new(client_id=985UL, initial~).unwrap()
    defer a.destroy()
    let expected = @core.State::new(initial, prefix="985")
      .unwrap()
      .apply(InsertDivider)
      .snapshot().document
    a.dispatch(InsertDivider)
    assert_eq(a.view().snapshot.document, expected)
    assert_eq(expected.validate(), None)
    assert_true(expected.leaves().any(leaf => leaf.text == "child"))
  }
}

///|
test "deleting the sole quoted divider retains one empty quoted paragraph" {
  let doc : @core.Document = { blocks: [Quote("q", [Text("d", Divider, [])])], }
  let a = Session::new(client_id=981UL, initial=doc).unwrap()
  defer a.destroy()
  let expected = @core.State::new(doc, prefix="981")
    .unwrap()
    .apply(DeleteBlock("d"))
    .snapshot().document
  a.dispatch(DeleteBlock("d"))
  assert_eq(a.view().snapshot.document, expected)
  let b = Session::join(client_id=982UL, a.export_update()).unwrap()
  defer b.destroy()
  assert_eq(b.view().snapshot.document, expected)
  a.dispatch(Undo)
  exchange(a, b)
  assert_eq(a.view().snapshot.document, doc)
}

///|
test "display math source converges across replicas and keeps undo history" {
  let alice = Session::new(client_id=987UL, initial={
    blocks: [@core.Block::paragraph("p", "Before")],
  }).unwrap()
  defer alice.destroy()
  let bob = Session::join(client_id=988UL, alice.export_update()).unwrap()
  defer bob.destroy()
  alice.dispatch_group([Select(6, 6), InsertMathBlock("\\frac{a}{b}")])
  bob.receive(alice.export_update()).unwrap()
  assert_eq(alice.required_schema(), 15)
  assert_eq(alice.view().snapshot.document, bob.view().snapshot.document)
  let formula = alice.view().snapshot.document.leaves()[1]
  alice.dispatch_group([
    Select(formula.start, formula.start + 1),
    SetMathBlock(formula.id, "x^2 + y^2"),
  ])
  bob.receive(alice.export_update()).unwrap()
  assert_eq(alice.view().snapshot.document, bob.view().snapshot.document)
  assert_eq(formula.kind, @core.MathBlock("\\frac{a}{b}"))
  alice.dispatch(Undo)
  bob.receive(alice.export_update()).unwrap()
  assert_eq(alice.view().snapshot.document, bob.view().snapshot.document)
  assert_eq(
    alice.view().snapshot.document.block(formula.id),
    Some(Text(formula.id, @core.MathBlock("\\frac{a}{b}"), [])),
  )
}

///|
test "rich clipboard endpoints around multiple dividers match shared projections" {
  let initial : @core.Document = {
    blocks: [
      @core.Block::paragraph("a", "ab"),
      Text("d", Divider, []),
      @core.Block::paragraph("b", "cd"),
      Text("e", Divider, []),
      @core.Block::paragraph("c", "ef"),
    ],
  }
  let fragments : Array[Array[@core.Block]] = [
    [Text("x", Divider, [])],
    [Text("x", Divider, []), @core.Block::paragraph("y", "tail")],
    [@core.Block::paragraph("x", "head"), Text("y", Divider, [])],
    [@core.Block::paragraph("x", "text")],
  ]
  for moved in [false, true] {
    for start in 0..<=12 {
      for end in start..<=12 {
        for blocks in fragments {
          let a = Session::new(client_id=979UL, initial~).unwrap()
          defer a.destroy()
          if moved {
            a.dispatch(MoveBlock("c", "a", false))
          }
          let doc = a.view().snapshot.document
          let fragment : @core.Fragment = {
            version: 1,
            open_start: false,
            open_end: false,
            blocks,
          }
          let expected = @core.State::new(doc, prefix="979")
            .unwrap()
            .apply(Select(start, end))
            .apply(PasteFragment(fragment))
            .snapshot().document
          a.dispatch_group([Select(start, end), PasteFragment(fragment)])
          assert_eq(expected.validate(), None)
          if a.view().snapshot.document != expected {
            println("moved=\{moved} paste \{start}..\{end}")
            assert_eq(a.view().snapshot.document, expected)
          }
        }
      }
    }
  }
}

///|
test "text selection before a divider stays in its paragraph after remote input" {
  let a = Session::new(client_id=977UL, initial={
    blocks: [
      @core.Block::paragraph("a", "before"),
      Text("d", Divider, []),
      @core.Block::paragraph("b", "after"),
    ],
  }).unwrap()
  defer a.destroy()
  let b = Session::join(client_id=978UL, a.export_update()).unwrap()
  defer b.destroy()
  a.dispatch(Select(6, 6))
  b.dispatch_group([Select(9, 9), Insert("peer ")])
  exchange(a, b)
  assert_eq(a.view().snapshot.selection.focus, { block: "a", offset: 6, })
}

///|
test "rich paste can replace and surround selected divider boundaries" {
  let doc : @core.Document = {
    blocks: [
      @core.Block::paragraph("a", "before"),
      Text("d", Divider, []),
      @core.Block::paragraph("b", "after"),
    ],
  }
  let cases : Array[Array[@core.Block]] = [
    [Text("x", Divider, [])],
    [Text("x", Divider, []), @core.Block::paragraph("y", "tail")],
    [@core.Block::paragraph("x", "head"), Text("y", Divider, [])],
    [@core.Block::paragraph("x", "text")],
  ]
  for blocks in cases {
    let fragment : @core.Fragment = {
      version: 1,
      open_start: false,
      open_end: false,
      blocks,
    }
    for (start, end) in [(7, 7), (7, 8), (8, 8)] {
      let a = Session::new(client_id=975UL, initial=doc).unwrap()
      defer a.destroy()
      let expected = @core.State::new(doc, prefix="975")
        .unwrap()
        .apply(Select(start, end))
        .apply(PasteFragment(fragment))
        .snapshot().document
      a.dispatch_group([Select(start, end), PasteFragment(fragment)])
      assert_eq(expected.validate(), None)
      assert_eq(a.view().snapshot.document, expected)
    }
  }
}

///|
test "atomic replacement endpoints match shared offsets" {
  let doc : @core.Document = {
    blocks: [
      @core.Block::paragraph("a", "ab"),
      Text("d", Divider, []),
      @core.Block::paragraph("b", "cd"),
    ],
  }
  for moved in [false, true] {
    for start in 0..<=8 {
      for end in start..<=8 {
        for text in ["", "x", "\n"] {
          let a = Session::new(client_id=969UL, initial=doc).unwrap()
          defer a.destroy()
          if moved {
            a.dispatch(MoveBlock("b", "a", false))
          }
          let before = a.view().snapshot.document
          let expected = @core.State::new(before, prefix="969")
            .unwrap()
            .apply(Replace(start, end, text))
            .snapshot().document
          a.dispatch(Replace(start, end, text))
          assert_eq(a.view().snapshot.document, expected)
          assert_eq(expected.validate(), None)
        }
      }
    }
  }
}

///|
test "divider paste and cross-block replacement agree with pure projections" {
  let fragment : @core.Fragment = {
    version: 1,
    open_start: false,
    open_end: false,
    blocks: [Text("line", Divider, [])],
  }
  for moved in [false, true] {
    for offset in [0, 3, 6] {
      let a = Session::new(client_id=965UL, initial={
        blocks: [
          @core.Block::paragraph("a", "before"),
          @core.Block::paragraph("b", "after"),
        ],
      }).unwrap()
      defer a.destroy()
      if moved {
        a.dispatch(MoveBlock("b", "a", false))
      }
      let doc = a.view().snapshot.document
      let at = doc.offset_of({ block: "a", offset, })
      let expected = @core.State::new(doc, prefix="965")
        .unwrap()
        .apply(Select(at, at))
        .apply(PasteFragment(fragment))
        .snapshot().document
      a.dispatch_group([Select(at, at), PasteFragment(fragment)])
      assert_eq(a.view().snapshot.document, expected)
      assert_eq(expected.validate(), None)
      let b = Session::join(client_id=966UL, a.export_update()).unwrap()
      defer b.destroy()
      let text = a.view().snapshot.document.plain_text()
      let plan = @core.State::new(expected, prefix="965")
        .unwrap()
        .apply(Replace(0, text.length(), "replacement"))
        .snapshot().document
      a.dispatch(Replace(0, text.length(), "replacement"))
      exchange(a, b)
      assert_eq(a.view().snapshot.document, plan)
      assert_eq(plan.validate(), None)
    }
  }
}

///|
test "concurrent typing wins over an empty-block divider conversion" {
  let a = Session::new(client_id=967UL, initial=@core.Document::empty()).unwrap()
  defer a.destroy()
  let b = Session::join(client_id=968UL, a.export_update()).unwrap()
  defer b.destroy()
  a.dispatch(InsertDivider)
  b.dispatch(Insert("Do not hide peer text"))
  exchange(a, b)
  assert_eq(a.view().snapshot.document, b.view().snapshot.document)
  assert_eq(a.view().snapshot.document.validate(), None)
  assert_true(
    a.view().snapshot.document
    .leaves()
    .any(leaf => leaf.kind == Paragraph && leaf.text == "Do not hide peer text"),
  )
  let leaf = a.view().snapshot.document
    .leaves()
    .iter()
    .find_first(leaf => leaf.text == "Do not hide peer text")
    .unwrap()
  a.dispatch_group([Select(leaf.start + 7, leaf.start + 7), Insert(" visible")])
  exchange(a, b)
  assert_true(
    a.view().snapshot.document
    .leaves()
    .any(leaf => leaf.text == "Do not  visiblehide peer text"),
  )
  assert_eq(a.view().snapshot.document, b.view().snapshot.document)
}

///|
test "divider commands match the pure planner before and after block reordering" {
  for moved in [false, true] {
    let initial : @core.Document = {
      blocks: [
        @core.Block::paragraph("a", "before"),
        @core.Block::paragraph("b", "after"),
      ],
    }
    let a = Session::new(client_id=961UL, initial~).unwrap()
    defer a.destroy()
    if moved {
      a.dispatch(MoveBlock("b", "a", false))
    }
    let before = a.view().snapshot.document
    let at = before.offset_of({ block: "a", offset: 0, })
    let expected = @core.State::new(before, prefix="961")
      .unwrap()
      .apply(Select(at, at))
      .apply(InsertDivider)
      .snapshot().document
    a.dispatch_group([Select(at, at), InsertDivider])
    assert_eq(a.view().snapshot.document, expected)
    assert_eq(a.required_schema(), 6)
    let b = Session::join(client_id=962UL, a.export_update()).unwrap()
    defer b.destroy()
    assert_eq(b.view().snapshot.document, expected)
    a.dispatch(Undo)
    exchange(a, b)
    assert_eq(a.view().snapshot.document, before)
    a.dispatch(Redo)
    exchange(a, b)
    assert_eq(a.view().snapshot.document, expected)
    let divider = expected
      .leaves()
      .iter()
      .find_first(leaf => leaf.kind == Divider)
      .unwrap()
    a.dispatch(DuplicateBlock(divider.id))
    exchange(a, b)
    assert_eq(
      a.view().snapshot.document
      .leaves()
      .filter(leaf => leaf.kind == Divider)
      .length(),
      2,
    )
    a.dispatch_group([
      Select(divider.start, divider.start + 1),
      Insert("replacement"),
    ])
    exchange(a, b)
    assert_eq(a.view().snapshot.document.validate(), None)
    assert_true(
      a.view().snapshot.document
      .leaves()
      .any(leaf => leaf.text == "replacement"),
    )
  }
}

///|
test "divider clipboard round trip and relative selection survive peer edits" {
  let a = Session::new(client_id=963UL, initial={
    blocks: [Text("d", Divider, []), @core.Block::paragraph("p", "after")],
  }).unwrap()
  defer a.destroy()
  a.dispatch(Select(0, 1))
  let (anchor, focus) = a.selection_anchors()
  let b = Session::join(client_id=964UL, a.export_update()).unwrap()
  defer b.destroy()
  b.dispatch_group([Select(2, 2), Insert("peer ")])
  exchange(a, b)
  let resolved = a.resolve_selection(anchor, focus).unwrap()
  assert_eq(resolved.anchor, { block: "d", offset: 0, })
  assert_eq(resolved.focus, { block: "d", offset: 1, })
  a.dispatch(Select(0, 1))
  let fragment = a.view().snapshot.fragment().unwrap()
  a.dispatch_group([Select(2, 2), PasteFragment(fragment)])
  exchange(a, b)
  assert_eq(a.view().snapshot.document.validate(), None)
  assert_eq(
    a.view().snapshot.document
    .leaves()
    .filter(leaf => leaf.kind == Divider)
    .length(),
    2,
  )
}
