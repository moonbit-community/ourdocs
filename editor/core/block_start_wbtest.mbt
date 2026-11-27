///|
test "Backspace at text-block start resets type before removing any content" {
  for kind in [Heading(1), Heading(2), Heading(3), Heading(4)] {
    for text in ["", "Keep 中文😀"] {
      for prefix in [false, true] {
        let blocks = if prefix {
          [Block::paragraph("before", "Before")]
        } else {
          []
        }
        blocks.push(
          Text(
            "target",
            kind,
            if text.is_empty() {
              []
            } else {
              [{ text, marks: [], }]
            },
          ),
        )
        let state = State::new({ blocks, }).unwrap()
        let start = state.snapshot().document.leaves().last().unwrap().start
        let converted = state.apply(Select(start, start)).apply(Backspace)
        let leaf = converted.snapshot().document.leaves().last().unwrap()
        assert_eq(leaf.id, "target")
        assert_eq(leaf.kind, Paragraph)
        assert_eq(leaf.text, text)
        assert_eq(converted.snapshot().selection.focus.offset, 0)
        if prefix {
          assert_eq(
            converted.apply(Backspace).snapshot().document.leaves().length(),
            1,
          )
        }
      }
    }
  }
}

///|
test "Backspace at a heading or code block start removes the preceding empty paragraph" {
  for
    kind in [
      Heading(1),
      Heading(2),
      Heading(3),
      Heading(4),
      CodeBlock("moonbit"),
    ] {
    let before = Block::paragraph("before", "Before")
    let target = Text("target", kind, [{ text: "Keep 中文😀", marks: [], }])
    let after = Block::paragraph("after", "After")
    let state = State::new({
      blocks: [before, Block::paragraph("empty", ""), target, after],
    }).unwrap()
    let start = state.snapshot().document.leaves()[2].start
    let next = state.apply(Select(start, start)).apply(Backspace)
    assert_eq(next.snapshot().document.blocks, [before, target, after])
    assert_eq(next.operations(), [RemoveTextBlock("empty")])
    let point = Point::{ block: "target", offset: 0, }
    assert_eq(next.snapshot().selection, { anchor: point, focus: point, })
  }
}

///|
test "Backspace at a list item start exits the list before removing the preceding empty paragraph" {
  for kind in [BulletedList, NumberedList, Todo(false, 0)] {
    for runs in [[], [{ text: "Keep 中文😀", marks: [Bold], }]] {
      let empty = Block::paragraph("empty", "")
      let before = Block::paragraph("before", "Before")
      let state = State::new({
        blocks: [before, empty, Text("item", kind, runs)],
      }).unwrap()
      let start = state.snapshot().document.leaves()[2].start
      let selected = state.apply(Select(start, start))
      let exited = selected.apply(Backspace)
      assert_eq(exited.snapshot().document.blocks, [
        before,
        empty,
        Text("item", Paragraph, runs),
      ])
      assert_eq(exited.operations(), [SetBlockKind("item", Paragraph)])
      assert_eq(exited.snapshot().selection, selected.snapshot().selection)
      assert_eq(exited.apply(Backspace).snapshot().document.blocks.length(), 2)
    }
  }
}

///|
test "Backspace selects empty code before removal and preserves nonempty code" {
  for text in ["", "  ", "Source"] {
    let original : Document = {
      blocks: [
        Text(
          "code",
          CodeBlock("moonbit"),
          if text.is_empty() {
            []
          } else {
            [{ text, marks: [], }]
          },
        ),
        Block::paragraph("next", "Keep"),
      ],
    }
    let first = State::new(original).unwrap().apply(Backspace)
    assert_eq(first.snapshot().document, original)
    assert_true(first.operations().is_empty())
    assert_eq(
      first.selected_empty_code(),
      if text.is_empty() {
        Some("code")
      } else {
        None
      },
    )
    let next = first.apply(Backspace)
    if text.is_empty() {
      assert_eq(next.snapshot().document.blocks, [
        Block::paragraph("next", "Keep"),
      ])
      let typing = first.apply(Insert("Typed"))
      assert_eq(
        typing.snapshot().document.leaves()[0].kind,
        CodeBlock("moonbit"),
      )
      assert_eq(typing.selected_empty_code(), None)
      assert_eq(first.apply(Select(0, 0)).selected_empty_code(), None)
    } else {
      assert_eq(next.snapshot().document, original)
    }
  }
}

///|
test "Backspace merges noninitial children while the first paragraph exits one container" {
  let state = State::new({
    blocks: [
      Quote("q", [
        Block::paragraph("a", "First"),
        Block::paragraph("b", "Keep"),
        Block::paragraph("c", "Last"),
      ]),
    ],
  }).unwrap()
  let merged = state.apply(Select(6, 6)).apply(Backspace).snapshot()
  assert_eq(merged.document.leaves().map(leaf => leaf.text), [
    "FirstKeep", "Last",
  ])
  assert_eq(merged.document.quote_paths()["a"], ["q"])
  assert_eq(merged.document.quote_paths()["c"], ["q"])
  assert_eq(merged.selection.focus, { block: "a", offset: 5, })
  let lifted = state.apply(Backspace).snapshot()
  assert_eq(lifted.document.leaves(), state.snapshot().document.leaves())
  assert_true(lifted.document.quote_paths()["a"].is_empty())
  assert_eq(lifted.document.quote_paths()["b"], ["q"])
  assert_eq(lifted.document.quote_paths()["c"], ["q"])
  assert_true(lifted.document.validate() is None)
}

///|
test "Backspace at an atomic boundary selects before deleting for images and dividers" {
  let image = ImageAttributes::new("att-" + "a".repeat(32), "Image")
  for kind in [Divider, Image(image)] {
    for suffix in ["Keep", " "] {
      let state = State::new({
        blocks: [Text("object", kind, []), Block::paragraph("after", suffix)],
      }).unwrap()
      let selected = state.apply(Select(2, 2)).apply(Backspace)
      assert_eq(selected.snapshot().document, state.snapshot().document)
      assert_eq(selected.snapshot().selection.anchor, {
        block: "object",
        offset: 0,
      })
      assert_eq(selected.snapshot().selection.focus, {
        block: "object",
        offset: 1,
      })
      let removed = selected.apply(Backspace).snapshot()
      assert_eq(removed.document.leaves().length(), 1)
      assert_eq(removed.document.leaves()[0].id, "after")
      assert_eq(removed.document.leaves()[0].text, suffix)
      let at_end = state.apply(Select(1, 1)).apply(Backspace)
      assert_eq(at_end.snapshot().document, state.snapshot().document)
      assert_eq(at_end.snapshot().selection, selected.snapshot().selection)
    }
  }
}

///|
test "empty paragraphs after any atom are removed as the atom is selected" {
  for kind in [Divider, Image(test_image_attrs())] {
    for trailing in [false, true] {
      let blocks = [
        Block::paragraph("before", "Before"),
        Text("atom", kind, []),
        Block::paragraph("empty", ""),
      ]
      if trailing {
        blocks.push(Block::paragraph("after", "After"))
      }
      let state = State::new({ blocks, }).unwrap()
      let empty = state.snapshot().document.leaves()[2]
      let selected = state
        .apply(Select(empty.start, empty.start))
        .apply(Backspace)
      assert_eq(
        selected.snapshot().document.leaves().map(leaf => leaf.id),
        if trailing {
          ["before", "atom", "after"]
        } else {
          ["before", "atom"]
        },
      )
      assert_eq(selected.operations(), [RemoveTextBlock("empty")])
      assert_eq(selected.snapshot().selection, {
        anchor: { block: "atom", offset: 0, },
        focus: { block: "atom", offset: 1, },
      })
      assert_eq(selected.snapshot().document.leaves()[1].kind, kind)
      assert_eq(selected.snapshot().document.validate(), None)
      let removed = selected.apply(Backspace)
      assert_eq(
        removed.snapshot().document.leaves().map(leaf => leaf.id),
        if trailing {
          ["before", "after"]
        } else {
          ["before"]
        },
      )
    }
  }
}

///|
test "removing the empty paragraph preserves a sole atom until the second Backspace" {
  for kind in [Divider, Image(test_image_attrs())] {
    let state = State::new({
      blocks: [Text("atom", kind, []), Block::paragraph("empty", "")],
    }).unwrap()
    let selected = state.apply(Select(2, 2)).apply(Backspace)
    assert_eq(selected.snapshot().document.blocks, [Text("atom", kind, [])])
    assert_eq(selected.snapshot().selection.anchor.block, "atom")
    assert_eq(selected.snapshot().selection.focus.offset, 1)
    assert_eq(selected.apply(Backspace).snapshot().document.blocks, [
      Block::paragraph("atom", ""),
    ])
  }
}

///|
test "text kind and quote exit rules precede empty atomic-boundary deletion" {
  for kind in [Heading(1), BulletedList] {
    let state = State::new({
        blocks: [Text("atom", Divider, []), Text("empty", kind, [])],
      })
      .unwrap()
      .apply(Select(2, 2))
    let reset = state.apply(Backspace)
    assert_eq(reset.snapshot().document.leaves().map(leaf => leaf.id), [
      "atom", "empty",
    ])
    assert_eq(reset.snapshot().document.leaves()[1].kind, Paragraph)
    assert_eq(
      reset.apply(Backspace).snapshot().document.leaves().map(leaf => leaf.id),
      ["atom"],
    )
  }
  let quoted = State::new({
      blocks: [
        Text("atom", Divider, []),
        Quote("q", [Block::paragraph("empty", "")]),
      ],
    })
    .unwrap()
    .apply(Select(2, 2))
  let lifted = quoted.apply(Backspace)
  assert_eq(lifted.snapshot().document.blocks, [
    Text("atom", Divider, []),
    Block::paragraph("empty", ""),
  ])
  assert_eq(
    lifted.apply(Backspace).snapshot().document.leaves().map(leaf => leaf.id),
    ["atom"],
  )
}

///|
test "adjacent atoms are selected without deleting their neighbor" {
  let state = State::new({
    blocks: [
      Text("first", Divider, []),
      Text("second", Image(test_image_attrs()), []),
    ],
  }).unwrap()
  let next = state.apply(Select(2, 2)).apply(Backspace)
  assert_eq(next.snapshot().document, state.snapshot().document)
  assert_eq(next.snapshot().selection, {
    anchor: { block: "first", offset: 0, },
    focus: { block: "first", offset: 1, },
  })
  assert_true(next.operations().is_empty())
}
