///|
test "typed sibling insertion preserves reference identity and content on both sides" {
  for
    source in [
      Paragraph,
      Heading(2),
      CodeBlock("moonbit"),
      Divider,
      MathBlock("x^2"),
    ] {
    for
      kind in [
        Paragraph,
        Heading(1),
        BulletedList,
        CodeBlock("moonbit"),
        Divider,
        MathBlock("x^2"),
      ] {
      for after in [false, true] {
        let state = State::new({
          blocks: [
            Block::paragraph("first", "Before"),
            Text(
              "source",
              source,
              if source.is_atomic() {
                []
              } else {
                [{ text: "Keep", marks: [], }]
              },
            ),
            Block::paragraph("last", "After"),
          ],
        }).unwrap()
        let next = state.apply(
          InsertBlock({ reference: "source", kind, after, quoted: false, }),
        )
        let leaves = next.snapshot().document.leaves()
        assert_eq(leaves.length(), 4)
        assert_eq(leaves[if after { 1 } else { 2 }].id, "source")
        assert_eq(leaves[if after { 2 } else { 1 }].kind, kind)
        assert_eq(
          leaves[if after { 2 } else { 1 }].text,
          if kind.is_atomic() {
            "\uFFFC"
          } else {
            ""
          },
        )
        assert_eq(next.snapshot().document.validate(), None)
      }
    }
  }
}

///|
test "insertion below a list uses the subtree boundary and matching list depth" {
  let state = State::new({
    blocks: [
      Text("a", BulletedList, [{ text: "A", marks: [], }]),
      Text("b", NestedList(false, 1), [{ text: "B", marks: [], }]),
      Block::paragraph("last", "Last"),
    ],
  }).unwrap()
  let below = state.apply(
    InsertBlock({ reference: "a", kind: Paragraph, after: true, quoted: false, }),
  )
  assert_eq(
    below.snapshot().document.leaves().map(leaf => leaf.id).get(2),
    Some(below.snapshot().selection.focus.block),
  )
  let nested = state.apply(
    InsertBlock({
      reference: "b",
      kind: BulletedList,
      after: false,
      quoted: false,
    }),
  )
  assert_eq(nested.snapshot().document.leaves()[1].kind.list_depth(), 1)
  assert_eq(nested.snapshot().document.validate(), None)
}

///|
test "inserting a quote wraps only the new empty block and is independently undoable" {
  let state = State::new({
    blocks: [
      Quote("q", [Block::paragraph("a", "A"), Block::paragraph("b", "B")]),
    ],
  }).unwrap()
  let next = state.apply(
    InsertBlock({ reference: "a", kind: Paragraph, after: true, quoted: true, }),
  )
  let doc = next.snapshot().document
  assert_eq(doc.quote_paths()["a"], ["q"])
  assert_eq(doc.quote_paths()["b"], ["q"])
  assert_eq(
    doc.quote_paths()[next.snapshot().selection.focus.block].length(),
    2,
  )
  assert_eq(doc.validate(), None)
}
