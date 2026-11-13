///|
fn deletion_scope(block : Block, depth : Int32) -> Block {
  let mut nested = block
  for level in 0..<depth {
    nested = Quote("quote:\{level}", [nested])
  }
  nested
}

///|
fn deletion_target(kind : TextKind) -> Block {
  Text(
    "target",
    kind,
    if kind.is_atomic() {
      []
    } else {
      [
        {
          text: "Keep 中文😀",
          marks: if kind is CodeBlock(_) {
            []
          } else {
            [Bold]
          },
        },
      ]
    },
  )
}

///|
test "block removal preserves the last editable child at every container depth" {
  for
    kind in [
      Paragraph,
      Heading(2),
      BulletedList,
      CodeBlock("moonbit"),
      Divider,
      Image(test_image_attrs()),
    ] {
    for depth in 0..<4 {
      for outside in [false, true] {
        if depth == 0 && outside {
          continue
        }
        let blocks = [deletion_scope(deletion_target(kind), depth)]
        let expected = [deletion_scope(Block::paragraph("target", ""), depth)]
        if outside {
          blocks.insert(0, Block::paragraph("before", "Before"))
          blocks.push(Block::paragraph("after", "After"))
          expected.insert(0, Block::paragraph("before", "Before"))
          expected.push(Block::paragraph("after", "After"))
        }
        let state = State::new({ blocks, }).unwrap()
        let removed = state.apply(DeleteBlock("target"))
        assert_eq(removed.snapshot().document.blocks, expected)
        assert_eq(removed.snapshot().selection, {
          anchor: { block: "target", offset: 0, },
          focus: { block: "target", offset: 0, },
        })
        assert_true(removed.snapshot().marks.is_empty())
        assert_eq(removed.snapshot().document.validate(), None)
        assert_false(
          removed.operations().any(operation => operation is SetQuotePath(_, _)),
        )
      }
    }
  }
}

///|
test "all selected atomic deletion paths retain the container until a later Backspace" {
  for kind in [Divider, Image(test_image_attrs())] {
    let doc : Document = {
      blocks: [
        Block::paragraph("before", "Before"),
        deletion_scope(Text("target", kind, []), 2),
        Block::paragraph("after", "After"),
      ],
    }
    let initial = State::new(doc).unwrap()
    let target = doc.leaves()[1]
    let start = target.start
    let end = start + 1
    for (a, b) in [(start, end), (end, start)] {
      for
        command in [
          Backspace,
          DeleteForward,
          Insert(""),
          PasteText(""),
          Replace(start, end, ""),
          InputText(start, end, ""),
        ] {
        let removed = initial.apply(Select(a, b)).apply(command)
        assert_eq(removed.snapshot().document.quote_paths()["target"], [
          "quote:1", "quote:0",
        ])
        let leaf = removed.snapshot().document.leaves()[1]
        assert_eq(leaf.kind, Paragraph)
        assert_eq(leaf.text, "")
        let exited = removed.apply(Backspace)
        assert_eq(exited.snapshot().document.quote_paths()["target"], [
          "quote:1",
        ])
        assert_eq(
          exited.apply(Backspace).snapshot().document.quote_paths()["target"],
          [],
        )
      }
    }
  }
}

///|
test "removing a block with surviving siblings keeps the caret in its editing scope" {
  for kind in [Paragraph, Heading(1), Divider, Image(test_image_attrs())] {
    for target_first in [true, false] {
      let children = if target_first {
        [deletion_target(kind), Block::paragraph("sibling", "Stay")]
      } else {
        [Block::paragraph("sibling", "Stay"), deletion_target(kind)]
      }
      let state = State::new({
        blocks: [
          Block::paragraph("before", "Before"),
          Quote("quote", children),
          Block::paragraph("after", "After"),
        ],
      }).unwrap()
      let removed = state.apply(DeleteBlock("target"))
      assert_eq(
        removed.snapshot().document.blocks[1],
        Quote("quote", [Block::paragraph("sibling", "Stay")]),
      )
      assert_eq(removed.snapshot().selection.focus, {
        block: "sibling",
        offset: if target_first {
          0
        } else {
          4
        },
      })
      assert_eq(removed.operations(), [RemoveTextBlock("target")])
    }
  }
}

///|
test "removing a complete list subtree leaves one paragraph in its original container" {
  let state = State::new({
    blocks: [
      Quote("outer", [
        Quote("inner", [
          Text("target", BulletedList, [{ text: "Parent", marks: [], }]),
          Text("child", NestedList(true, 1), [{ text: "Child", marks: [], }]),
        ]),
      ]),
      Block::paragraph("after", "After"),
    ],
  }).unwrap()
  let removed = state.apply(DeleteBlock("target"))
  assert_eq(removed.snapshot().document.blocks, [
    Quote("outer", [Quote("inner", [Block::paragraph("target", "")])]),
    Block::paragraph("after", "After"),
  ])
  assert_true(removed.operations().contains(RemoveTextBlock("child")))
  assert_false(removed.operations().contains(RemoveTextBlock("target")))
}

///|
test "first paragraph exits one scope regardless of content or following children" {
  for text in ["", "Keep 中文😀"] {
    for sibling in [false, true] {
      let children = [Block::paragraph("target", text)]
      if sibling {
        children.push(Block::paragraph("sibling", "Stay"))
      }
      let doc : Document = {
        blocks: [
          Block::paragraph("before", "Before"),
          Quote("outer", [Quote("inner", children)]),
          Block::paragraph("after", "After"),
        ],
      }
      let state = State::new(doc).unwrap().apply(Select(7, 7))
      let next = state.apply(Backspace).snapshot()
      assert_eq(next.document.quote_paths()["target"], ["outer"])
      assert_eq(next.document.leaves()[1].text, text)
      assert_eq(next.selection.focus, { block: "target", offset: 0, })
      if sibling {
        assert_eq(next.document.quote_paths()["sibling"], ["outer", "inner"])
      }
      assert_eq(next.document.validate(), None)
    }
  }
}

///|
test "noninitial empty paragraphs delete inside their scope and boundaries never merge scopes" {
  let doc : Document = {
    blocks: [
      Block::paragraph("before", "Before"),
      Quote("q", [Block::paragraph("a", "Keep"), Block::paragraph("empty", "")]),
      Quote("other", [Text("atom", Divider, [])]),
      Block::paragraph("after", "After"),
    ],
  }
  let initial = State::new(doc).unwrap()
  let removed = initial.apply(Select(12, 12)).apply(Backspace)
  assert_eq(removed.snapshot().document.quote_paths()["a"], ["q"])
  assert_eq(removed.snapshot().document.leaves().map(leaf => leaf.id), [
    "before", "a", "atom", "after",
  ])
  for leaf in doc.leaves() {
    let at_end = leaf.start + leaf.text.length()
    let state = initial.apply(Select(at_end, at_end))
    if leaf.id == "before" || leaf.id == "empty" || leaf.id == "atom" {
      assert_eq(state.apply(DeleteForward).snapshot().document, doc)
    }
  }
  let after = doc.leaves().last().unwrap()
  assert_eq(
    initial.apply(Select(after.start, after.start)).apply(Backspace).snapshot().document,
    doc,
  )
}

///|
test "moving the final child retains an empty source container for every block type" {
  for
    kind in [
      Paragraph,
      Heading(2),
      BulletedList,
      CodeBlock("text"),
      Divider,
      Image(test_image_attrs()),
    ] {
    for depth in 1..<4 {
      for after in [false, true] {
        let original = deletion_target(kind)
        let doc : Document = {
          blocks: [
            deletion_scope(original, depth),
            Block::paragraph("destination", "Destination"),
          ],
        }
        let state = State::new(doc).unwrap()
        let moved = state.apply(MoveBlock("target", "destination", after))
        let document = moved.snapshot().document
        let placeholder = document
          .leaves()
          .iter()
          .find_first(leaf => leaf.id != "target" && leaf.id != "destination")
          .unwrap()
        assert_eq(placeholder.kind, Paragraph)
        assert_eq(placeholder.text, "")
        assert_eq(
          document.quote_paths()[placeholder.id],
          doc.quote_paths()["target"],
        )
        assert_eq(document.quote_paths()["target"], [])
        assert_eq(
          document
          .leaves()
          .iter()
          .find_first(leaf => leaf.id == "target")
          .unwrap().runs,
          state.snapshot().document.leaves()[0].runs,
        )
        assert_eq(document.validate(), None)
        assert_eq(moved.snapshot().selection, state.snapshot().selection)
      }
    }
  }
}

///|
test "same-container reordering does not create a placeholder" {
  let state = State::new({
    blocks: [
      Quote("q", [Block::paragraph("a", "A"), Block::paragraph("b", "B")]),
    ],
  }).unwrap()
  let moved = state.apply(MoveBlock("a", "b", true))
  assert_eq(moved.snapshot().document.blocks, [
    Quote("q", [Block::paragraph("b", "B"), Block::paragraph("a", "A")]),
  ])
  assert_false(
    moved
    .operations()
    .any(operation => operation is InsertTextBlock(_, _, _, _)),
  )
}
