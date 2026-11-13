///|
test "a sole quoted child can move before or after its own container" {
  for
    kind in [
      Paragraph,
      Heading(2),
      CodeBlock("text"),
      Divider,
      Image(test_image_attrs()),
    ] {
    for after in [false, true] {
      let source = deletion_target(kind)
      let doc : Document = { blocks: [Quote("q", [source])], }
      let moved = State::new(doc)
        .unwrap()
        .apply(
          MoveBlockTo("target", if after { After("q") } else { Before("q") }),
        )
      assert_eq(
        moved.snapshot().document.blocks[if after { 1 } else { 0 }],
        source,
      )
      assert_eq(moved.snapshot().document.quote_paths()["target"], [])
      let remaining = moved.snapshot().document
        .leaves()
        .iter()
        .find_first(leaf => leaf.id != "target")
        .unwrap()
      assert_eq(remaining.kind, Paragraph)
      assert_eq(remaining.text, "")
      assert_eq(moved.snapshot().document.quote_paths()[remaining.id], ["q"])
    }
  }
}

///|
test "container moves retain complete subtrees and reject cycles" {
  let doc : Document = {
    blocks: [
      Quote("source", [
        Block::paragraph("a", "A"),
        Quote("inner", [Text("b", Divider, [])]),
      ]),
      Quote("target", [Block::paragraph("c", "C")]),
    ],
  }
  let state = State::new(doc).unwrap()
  let moved = state.apply(MoveBlockTo("source", After("target")))
  assert_eq(moved.snapshot().document.blocks, [doc.blocks[1], doc.blocks[0]])
  assert_eq(moved.snapshot().document.leaves().map(leaf => leaf.id), [
    "c", "a", "b",
  ])
  assert_eq(moved.snapshot().document.quote_paths()["b"], ["source", "inner"])
  assert_eq(
    state.apply(MoveBlockTo("source", Before("b"))).snapshot().document,
    doc,
  )
}

///|
test "explicit list-child destinations create the first child and preserve list subtrees" {
  for kind in [Paragraph, Heading(2), BulletedList, NumberedList] {
    let doc : Document = {
      blocks: [
        deletion_target(kind),
        Text("parent", NumberedList, [{ text: "Parent", marks: [], }]),
      ],
    }
    let moved = State::new(doc)
      .unwrap()
      .apply(MoveBlockTo("target", InsideList("parent")))
      .snapshot().document
    assert_eq(moved.leaves().map(leaf => leaf.id), ["parent", "target"])
    assert_eq(moved.leaves()[1].kind.list_depth(), 1)
    assert_eq(
      moved.leaves()[1].kind.list_base(),
      if kind.is_list() {
        kind
      } else {
        NumberedList
      },
    )
    assert_eq(moved.leaves()[1].runs, doc.leaves()[0].runs)
    assert_eq(moved.validate(), None)
  }
  let doc : Document = {
    blocks: [
      Text("a", BulletedList, []),
      Text("child", NestedList(false, 1), []),
      Text("parent", NumberedList, []),
    ],
  }
  let moved = State::new(doc)
    .unwrap()
    .apply(MoveBlockTo("a", InsideList("parent")))
    .snapshot().document
  assert_eq(moved.leaves().map(leaf => leaf.kind.list_depth()), [0, 1, 2])
  let state = State::new(doc).unwrap()
  assert_eq(
    state.apply(MoveBlockTo("a", InsideList("child"))).snapshot(),
    state.snapshot(),
  )
}
