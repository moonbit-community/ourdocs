///|
test "trailing paragraph survives reordered storage remote edits undo and reload" {
  for quoted in [false, true] {
    for moved in [false, true] {
      let code : @core.Block = Text("code", CodeBlock("moonbit"), [
        { text: "fn main {\n  println(\"中文😀\")\n}\n", marks: [], },
      ])
      let a = Session::new(client_id=10021UL, initial={
        blocks: [
          @core.Block::paragraph("first", "Before"),
          if quoted {
            Quote("q", [code])
          } else {
            code
          },
        ],
      }).unwrap()
      defer a.destroy()
      if moved {
        a.dispatch(MoveBlock("first", "code", true))
        a.dispatch(MoveBlock("first", "code", false))
      }
      a.clear_history().unwrap()
      let before = a.view().snapshot.document
      let b = Session::join(client_id=10022UL, a.export_update()).unwrap()
      defer b.destroy()
      a.dispatch(EnsureTrailingParagraph)
      let expected = @core.State::new(before, prefix="10021")
        .unwrap()
        .apply(EnsureTrailingParagraph)
        .snapshot()
      assert_eq(a.view().snapshot, expected)
      let created = expected.selection.focus.block
      b.dispatch_group([Select(0, 0), Insert("Remote ")])
      exchange(a, b)
      let concurrent = a.view().snapshot.document
      assert_eq(concurrent, b.view().snapshot.document)
      assert_eq(concurrent.quote_paths()[created], [])
      a.dispatch(EnsureTrailingParagraph)
      a.dispatch(Undo)
      exchange(a, b)
      assert_false(a.view().snapshot.document.has_trailing_paragraph())
      assert_eq(a.view().snapshot.document.leaves()[0].text, "Remote Before")
      a.dispatch(Redo)
      exchange(a, b)
      assert_eq(a.view().snapshot.document, concurrent)
      let reloaded = Session::join(client_id=10023UL, a.export_update()).unwrap()
      defer reloaded.destroy()
      assert_eq(reloaded.view().snapshot.document, concurrent)
      assert_eq(concurrent.validate(), None)
    }
  }
}

///|
test "trailing append keeps concurrent code tail text in its source block" {
  for moved in [false, true] {
    let a = Session::new(client_id=10025UL, initial={
      blocks: [
        @core.Block::paragraph("p", "Before"),
        Text("c", CodeBlock("moonbit"), [
          { text: "let value = 1\n", marks: [], },
        ]),
      ],
    }).unwrap()
    defer a.destroy()
    if moved {
      a.dispatch(MoveBlock("p", "c", true))
      a.dispatch(MoveBlock("p", "c", false))
    }
    a.clear_history().unwrap()
    let b = Session::join(client_id=10026UL, a.export_update()).unwrap()
    defer b.destroy()
    let old = b.view().snapshot.document
    let at = old.plain_text().length()
    a.dispatch(EnsureTrailingParagraph)
    b.dispatch_group([Select(at, at), Insert("// peer tail 中文😀\n")])
    exchange(a, b)
    let combined = a.view().snapshot.document
    assert_eq(combined, b.view().snapshot.document)
    assert_eq(combined.leaves()[1].kind, CodeBlock("moonbit"))
    assert_eq(
      combined.leaves()[1].text,
      "let value = 1\n// peer tail 中文😀\n",
    )
    assert_true(combined.has_trailing_paragraph())
    a.dispatch(Undo)
    exchange(a, b)
    assert_eq(a.view().snapshot.document.leaves().length(), 2)
    assert_eq(
      a.view().snapshot.document.leaves()[1].text,
      "let value = 1\n// peer tail 中文😀\n",
    )
    a.dispatch(Redo)
    exchange(a, b)
    assert_eq(a.view().snapshot.document, combined)
  }
}

///|
test "concurrent trailing appends retain both root paragraphs and peer edits" {
  let a = Session::new(client_id=10027UL, initial={
    blocks: [
      Text("code", CodeBlock("moonbit"), [{ text: "original\n", marks: [], }]),
    ],
  }).unwrap()
  defer a.destroy()
  let b = Session::join(client_id=10028UL, a.export_update()).unwrap()
  defer b.destroy()
  a.dispatch(EnsureTrailingParagraph)
  b.dispatch(EnsureTrailingParagraph)
  b.dispatch(Insert("peer paragraph"))
  exchange(a, b)
  assert_eq(a.view().snapshot.document, b.view().snapshot.document)
  let combined = a.view().snapshot.document
  assert_eq(combined.leaves().length(), 3)
  assert_eq(combined.leaves()[0].text, "original\n")
  assert_true(combined.leaves().any(leaf => leaf.text == "peer paragraph"))
  a.dispatch(Undo)
  exchange(a, b)
  assert_eq(a.view().snapshot.document.leaves().length(), 2)
  assert_true(
    a.view().snapshot.document
    .leaves()
    .any(leaf => leaf.text == "peer paragraph"),
  )
}

///|
test "undo trailing creation retains text a peer typed in the new paragraph" {
  for restored in [false, true] {
    let a = Session::new(client_id=10029UL, initial={
      blocks: [
        Text("code", CodeBlock("moonbit"), [{ text: "original\n", marks: [], }]),
      ],
    }).unwrap()
    defer a.destroy()
    a.dispatch(EnsureTrailingParagraph)
    if restored {
      a.dispatch(Undo)
      a.dispatch(Redo)
    }
    let b = Session::join(client_id=10030UL, a.export_update()).unwrap()
    defer b.destroy()
    let at = b.view().snapshot.document.plain_text().length()
    b.dispatch_group([Select(at, at), Insert("peer prose")])
    exchange(a, b)
    a.dispatch(Undo)
    exchange(a, b)
    assert_true(a.view().snapshot.document.plain_text().contains("peer prose"))
    assert_true(
      a.view().snapshot.document
      .leaves()
      .any(leaf => leaf.id == "code" && leaf.text == "original\n"),
    )
    assert_false(a.view().can_undo)
    assert_false(a.view().can_redo)
    assert_eq(a.view().snapshot.document, b.view().snapshot.document)
    let reloaded = Session::join(client_id=10031UL, a.export_update()).unwrap()
    defer reloaded.destroy()
    assert_eq(reloaded.view().snapshot.document, a.view().snapshot.document)
    a.dispatch(Insert("local followup"))
    a.dispatch(Undo)
    assert_true(a.view().snapshot.document.plain_text().contains("peer prose"))
    a.dispatch(Redo)
    assert_true(
      a.view().snapshot.document.plain_text().contains("local followup"),
    )
  }
}

///|
test "grouped trailing creation and local prose still undo and redo together" {
  let a = Session::new(client_id=10032UL, initial={
    blocks: [@core.Block::paragraph("p", "Before")],
  }).unwrap()
  defer a.destroy()
  let before = a.view().snapshot.document
  a.dispatch_group([EnsureTrailingParagraph, Insert("local prose")])
  let combined = a.view().snapshot.document
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, before)
  a.dispatch(Redo)
  assert_eq(a.view().snapshot.document, combined)
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, before)
}

///|
test "focusing existing trailing paragraph emits no update or undo item" {
  let a = Session::new(client_id=10024UL, initial=@core.Document::empty()).unwrap()
  defer a.destroy()
  let before = a.state_vector()
  a.dispatch(EnsureTrailingParagraph)
  assert_eq(a.state_vector(), before)
  assert_false(a.view().can_undo)
  a.dispatch(Insert("text"))
  a.dispatch(EnsureTrailingParagraph)
  let inserted = a.view().snapshot.document
  let vector = a.state_vector()
  a.dispatch(EnsureTrailingParagraph)
  assert_eq(a.state_vector(), vector)
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document.plain_text(), "text")
  a.dispatch(Redo)
  assert_eq(a.view().snapshot.document, inserted)
}
