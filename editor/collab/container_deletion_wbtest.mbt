///|
test "removing a quote boundary preserves the visible depth of adjacent lists" {
  let doc : @core.Document = {
    blocks: [
      Quote("q", [Text("a", NumberedList, [{ text: "A", marks: [], }])]),
      Text("b", NestedList(false, 1), [{ text: "B", marks: [], }]),
    ],
  }
  let a = Session::new(client_id=810UL, initial=doc).unwrap()
  defer a.destroy()
  let before = a.view().snapshot.document
  assert_eq(before.leaves()[1].kind, BulletedList)
  a.dispatch(ToggleQuote)
  assert_eq(
    a.view().snapshot.document,
    @core.State::new(before).unwrap().apply(ToggleQuote).snapshot().document,
  )
  assert_eq(a.view().snapshot.document.leaves()[1].kind, BulletedList)
}

///|
test "container child removal converges and restores contents with one undo" {
  for
    kind in [
      @core.Paragraph,
      @core.Heading(2),
      @core.CodeBlock("text"),
      @core.Divider,
      @core.Image(collab_image_attrs()),
    ] {
    for nested in [false, true] {
      let child : @core.Block = Text(
        "target",
        kind,
        if kind.is_atomic() {
          []
        } else {
          [{ text: "Keep", marks: [], }]
        },
      )
      let quote : @core.Block = Quote(
        "q",
        if nested {
          [Quote("inner", [child])]
        } else {
          [child]
        },
      )
      let doc : @core.Document = {
        blocks: [
          @core.Block::paragraph("before", "Before"),
          quote,
          @core.Block::paragraph("after", "After"),
        ],
      }
      let a = Session::new(client_id=811UL, initial=doc).unwrap()
      let b = Session::join(client_id=812UL, a.export_update()).unwrap()
      defer a.destroy()
      defer b.destroy()
      a.dispatch(DeleteBlock("target"))
      exchange(a, b)
      let expected = @core.State::new(doc)
        .unwrap()
        .apply(DeleteBlock("target"))
        .snapshot().document
      assert_eq(a.view().snapshot.document, expected)
      assert_eq(b.view().snapshot.document, expected)
      assert_eq(a.view().snapshot.selection.focus, {
        block: "target",
        offset: 0,
      })
      let restored = Session::join(client_id=813UL, a.export_update()).unwrap()
      defer restored.destroy()
      assert_eq(restored.view().snapshot.document, expected)
      a.dispatch(Undo)
      exchange(a, b)
      assert_eq(a.view().snapshot.document, doc)
      a.dispatch(Redo)
      exchange(a, b)
      assert_eq(a.view().snapshot.document, expected)
    }
  }
}

///|
test "moving the last child preserves the source container through collaboration and undo" {
  for
    kind in [
      @core.Paragraph,
      @core.Heading(2),
      @core.CodeBlock("text"),
      @core.Divider,
      @core.Image(collab_image_attrs()),
    ] {
    let doc : @core.Document = {
      blocks: [
        Quote("outer", [
          Quote("inner", [
            Text(
              "target",
              kind,
              if kind.is_atomic() {
                []
              } else {
                [{ text: "Keep", marks: [], }]
              },
            ),
          ]),
        ]),
        @core.Block::paragraph("destination", "Destination"),
      ],
    }
    let a = Session::new(client_id=814UL, initial=doc).unwrap()
    let b = Session::join(client_id=815UL, a.export_update()).unwrap()
    defer a.destroy()
    defer b.destroy()
    a.dispatch(MoveBlock("target", "destination", true))
    exchange(a, b)
    let expected = @core.State::new(doc, prefix="814")
      .unwrap()
      .apply(MoveBlock("target", "destination", true))
      .snapshot().document
    assert_eq(a.view().snapshot.document, expected)
    assert_eq(b.view().snapshot.document, expected)
    a.dispatch(Undo)
    exchange(a, b)
    assert_eq(a.view().snapshot.document, doc)
    a.dispatch(Redo)
    exchange(a, b)
    assert_eq(a.view().snapshot.document, expected)
  }
}

///|
test "real container destinations and complete quote moves converge and undo" {
  for whole in [false, true] {
    let doc : @core.Document = {
      blocks: [
        Quote("q", [
          @core.Block::paragraph("a", "A"),
          Quote("inner", [@core.Block::paragraph("b", "B")]),
        ]),
        @core.Block::paragraph("c", "C"),
      ],
    }
    let a = Session::new(client_id=816UL, initial=doc).unwrap()
    let b = Session::join(client_id=817UL, a.export_update()).unwrap()
    defer a.destroy()
    defer b.destroy()
    let command : @core.Command = if whole {
      MoveBlockTo("q", After("c"))
    } else {
      MoveBlockTo("b", Before("q"))
    }
    let expected = @core.State::new(doc, prefix="816")
      .unwrap()
      .apply(command)
      .snapshot().document
    a.dispatch(command)
    exchange(a, b)
    assert_eq(a.view().snapshot.document, expected)
    assert_eq(b.view().snapshot.document, expected)
    a.dispatch(Undo)
    exchange(a, b)
    assert_eq(a.view().snapshot.document, doc)
    a.dispatch(Redo)
    exchange(a, b)
    assert_eq(a.view().snapshot.document, expected)
  }
}

///|
test "replacing an empty paragraph converges and undoes as one move" {
  let source : @core.Block = Text("source", NumberedList, [
    { text: "Keep", marks: [Bold], },
  ])
  let child : @core.Block = Text("child", NestedList(true, 1), [
    { text: "Child", marks: [], },
  ])
  let doc : @core.Document = {
    blocks: [
      Quote("from", [source, child]),
      @core.Block::paragraph("middle", "Middle"),
      Quote("to", [@core.Block::paragraph("blank", "")]),
    ],
  }
  let a = Session::new(client_id=818UL, initial=doc).unwrap()
  let b = Session::join(client_id=819UL, a.export_update()).unwrap()
  defer a.destroy()
  defer b.destroy()
  a.dispatch(MoveBlockTo("source", ReplaceEmpty("blank")))
  exchange(a, b)
  let moved = a.view().snapshot.document
  assert_eq(moved.blocks[2], Quote("to", [source, child]))
  assert_eq(moved.block("blank"), None)
  assert_true(moved.blocks[0] is Quote("from", [Text(_, Paragraph, [])]))
  assert_eq(b.view().snapshot.document, moved)
  a.dispatch(Undo)
  exchange(a, b)
  assert_eq(a.view().snapshot.document, doc)
  assert_eq(b.view().snapshot.document, doc)
  a.dispatch(Redo)
  exchange(a, b)
  assert_eq(b.view().snapshot.document, moved)
}

///|
test "container handles duplicate delete and unwrap a whole subtree atomically" {
  let doc : @core.Document = {
    blocks: [
      Quote("q", [
        @core.Block::paragraph("a", "A"),
        Quote("nested", [Text("b", Divider, [])]),
      ]),
      @core.Block::paragraph("after", "After"),
    ],
  }
  for
    command in [
      @core.DuplicateBlock("q"),
      @core.DeleteBlock("q"),
      @core.UnwrapContainer("q"),
    ] {
    let a = Session::new(client_id=820UL, initial=doc).unwrap()
    let b = Session::join(client_id=821UL, a.export_update()).unwrap()
    defer a.destroy()
    defer b.destroy()
    let expected = @core.State::new(doc, prefix="820")
      .unwrap()
      .apply(command)
      .snapshot().document
    a.dispatch(command)
    exchange(a, b)
    assert_eq(a.view().snapshot.document, expected)
    assert_eq(expected.validate(), None)
    a.dispatch(Undo)
    exchange(a, b)
    assert_eq(a.view().snapshot.document, doc)
  }
}

///|
test "backward scope navigation keeps mutations and undo separate from caret movement" {
  for atom in [false, true] {
    let doc : @core.Document = {
      blocks: [
        Quote("q", [
          Text(
            "last",
            if atom {
              Divider
            } else {
              Paragraph
            },
            if atom {
              []
            } else {
              [{ text: "Text", marks: [], }]
            },
          ),
        ]),
        @core.Block::paragraph("empty", ""),
      ],
    }
    let a = Session::new(client_id=822UL, initial=doc).unwrap()
    let b = Session::join(client_id=823UL, a.export_update()).unwrap()
    defer a.destroy()
    defer b.destroy()
    let at = doc.leaves().last().unwrap().start
    a.dispatch(Select(at, at))
    a.dispatch(Backspace)
    exchange(a, b)
    assert_eq(a.view().snapshot.document.blocks, [doc.blocks[0]])
    assert_eq(a.view().snapshot.selection.focus.block, "last")
    assert_eq(
      a.view().snapshot.selection.anchor.offset,
      if atom {
        0
      } else {
        4
      },
    )
    assert_eq(
      a.view().snapshot.selection.focus.offset,
      if atom {
        1
      } else {
        4
      },
    )
    a.dispatch(Undo)
    exchange(a, b)
    assert_eq(a.view().snapshot.document, doc)
  }
}
