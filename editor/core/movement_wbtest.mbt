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
