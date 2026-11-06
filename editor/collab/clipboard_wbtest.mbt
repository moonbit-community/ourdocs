///|
fn rich_clipboard() -> @core.Fragment {
  {
    version: 1,
    open_start: false,
    open_end: false,
    blocks: [
      Text("source", NumberedList, [{ text: "First", marks: [Bold], }]),
      Text("child", NestedList(false, 1), [
        {
          text: "讨论 👩🏽‍💻",
          marks: [Italic, Link("https://example.org")],
        },
      ]),
      Quote("quote", [
        Text("quoted", Paragraph, [{ text: "Quoted", marks: [Code], }]),
      ]),
    ],
  }
}

///|
test "rich paste matches pure projection and is one undo unit on both peers" {
  for moved in [false, true] {
    let initial : @core.Document = {
      blocks: [
        Text("a", Paragraph, [{ text: "beforeAFTER", marks: [Italic], }]),
        @core.Block::paragraph("b", "stable"),
      ],
    }
    let a = Session::new(client_id=701UL, initial~).unwrap()
    if moved {
      a.dispatch(MoveBlock("a", "b", true))
    }
    let before = a.view().snapshot.document
    let b = Session::join(client_id=702UL, a.export_update()).unwrap()
    let at = before.offset_of({ block: "a", offset: 6, })
    a.dispatch(Select(at, at))
    let expected = @core.State::new(before, prefix="701")
      .unwrap()
      .apply(Select(at, at))
      .apply(PasteFragment(rich_clipboard()))
      .snapshot().document
    a.dispatch(PasteFragment(rich_clipboard()))
    assert_eq(a.view().snapshot.document, expected)
    exchange(a, b)
    assert_eq(a.view().snapshot.document.validate(), None)
    a.dispatch(Undo)
    exchange(a, b)
    assert_eq(a.view().snapshot.document, before)
    a.dispatch(Redo)
    exchange(a, b)
    assert_eq(a.view().snapshot.document, expected)
    let reloaded = Session::join(client_id=703UL, a.export_update()).unwrap()
    assert_eq(reloaded.view().snapshot.document, expected)
    reloaded.destroy()
    a.destroy()
    b.destroy()
  }
}

///|
test "rich paste preserves concurrent suffix input across undo and redo" {
  let a = Session::new(client_id=711UL, initial={
    blocks: [@core.Block::paragraph("a", "ABCD")],
  }).unwrap()
  let b = Session::join(client_id=712UL, a.export_update()).unwrap()
  a.dispatch(Select(2, 2))
  a.dispatch(PasteFragment(rich_clipboard()))
  b.dispatch(Select(3, 3))
  b.dispatch(Insert("!"))
  exchange(a, b)
  assert_true(a.view().snapshot.document.plain_text().has_suffix("C!D"))
  a.dispatch(Undo)
  exchange(a, b)
  assert_eq(a.view().snapshot.document.plain_text(), "ABC!D")
  a.dispatch(Redo)
  exchange(a, b)
  assert_true(a.view().snapshot.document.plain_text().has_suffix("C!D"))
  a.destroy()
  b.destroy()
}

///|
test "clipboard roundtrip never reuses source block or quote identities" {
  let a = Session::new(client_id=721UL, initial={
    blocks: rich_clipboard().blocks,
  }).unwrap()
  a.dispatch(Select(0, a.view().snapshot.document.plain_text().length()))
  let fragment = a.view().snapshot.fragment().unwrap()
  let original = a.view().snapshot.document
  a.dispatch(
    Select(original.plain_text().length(), original.plain_text().length()),
  )
  a.dispatch(PasteFragment(fragment))
  let doc = a.view().snapshot.document
  assert_eq(doc.validate(), None)
  let old_ids = original.leaves().map(leaf => leaf.id)
  for leaf in doc.leaves()[original.leaves().length():] {
    assert_false(old_ids.contains(leaf.id))
  }
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, original)
  a.destroy()
}

///|
test "paste projection matches committed state across open edges quotes and reordered ranges" {
  let fragments : Array[@core.Fragment] = [
    rich_clipboard(),
    { ..rich_clipboard(), open_start: true, open_end: true, },
    {
      version: 1,
      open_start: true,
      open_end: true,
      blocks: [
        Text("x", Heading(2), [{ text: "inline", marks: [Code, Bold], }]),
      ],
    },
    {
      version: 1,
      open_start: false,
      open_end: false,
      blocks: [
        Text("empty", NumberedList, []),
        Text("child", NestedList(true, 1), [{ text: "child", marks: [Italic], }]),
      ],
    },
  ]
  for moved in [false, true] {
    for fragment in fragments {
      for
        (start, end) in [
          (0, 0),
          (2, 2),
          (0, 5),
          (2, 8),
          (5, 6),
          (0, 18),
          (18, 18),
        ] {
        let initial : @core.Document = {
          blocks: [
            Quote("q", [
              Text("a", Paragraph, [{ text: "Alpha", marks: [Italic], }]),
              Text("b", NumberedList, [{ text: "Beta", marks: [Bold], }]),
              Text("c", NestedList(true, 1), [{ text: "Child", marks: [], }]),
            ]),
            @core.Block::paragraph("d", "End"),
          ],
        }
        let a = Session::new(client_id=731UL, initial~).unwrap()
        if moved {
          a.dispatch(MoveBlock("d", "a", false))
        }
        let before = a.view().snapshot.document
        let expected = @core.State::new(before, prefix="731")
          .unwrap()
          .apply(Select(start, end))
          .apply(PasteFragment(fragment))
          .snapshot()
        a.dispatch(Select(start, end))
        a.dispatch(PasteFragment(fragment))
        assert_eq(a.view().snapshot.document, expected.document)
        assert_eq(a.view().snapshot.selection, expected.selection)
        assert_eq(a.view().snapshot.document.validate(), None)
        let b = Session::join(client_id=732UL, a.export_update()).unwrap()
        assert_eq(b.view().snapshot.document, expected.document)
        a.dispatch(Undo)
        exchange(a, b)
        assert_eq(a.view().snapshot.document, before)
        a.dispatch(Redo)
        exchange(a, b)
        assert_eq(a.view().snapshot.document, expected.document)
        a.destroy()
        b.destroy()
      }
    }
  }
}
