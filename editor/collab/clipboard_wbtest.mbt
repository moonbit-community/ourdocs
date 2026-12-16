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
test "paste choice replaces the latest paste with one undo action" {
  let initial : @core.Document = {
    blocks: [@core.Block::paragraph("target", "")],
  }
  let session = Session::new(client_id=7891UL, initial~).unwrap()
  session.dispatch(
    PasteFragment({
      version: 1,
      open_start: true,
      open_end: true,
      blocks: [
        Text("source", Paragraph, [{ text: "formatted", marks: [Bold], }]),
      ],
    }),
  )
  let token = session.prepare_paste_choice((0, 0), plain="formatted")
  assert_true(session.choose_paste(token, "plain"))
  let leaf = session.view().snapshot.document.leaves()[0]
  assert_eq(leaf.text, "formatted")
  assert_eq(leaf.runs.map(run => run.marks), [[]])
  assert_true(session.view().can_undo)
  session.dispatch(Undo)
  assert_eq(session.view().snapshot.document.plain_text(), "")
}

///|
test "Markdown paste choice replaces a plain-text default paste" {
  let initial : @core.Document = {
    blocks: [@core.Block::paragraph("target", "")],
  }
  let session = Session::new(client_id=7892UL, initial~).unwrap()
  let markdown = @core.Fragment::{
    version: 1,
    open_start: false,
    open_end: false,
    blocks: [
      Text("heading", Heading(1), [{ text: "A title", marks: [], }]),
      Text("item", BulletedList, [{ text: "one", marks: [], }]),
    ],
  }
  session.dispatch(PasteText("# A title\n- one"))
  let token = session.prepare_paste_choice((0, 0), markdown~)
  assert_true(session.paste_choice_valid(token))
  assert_true(session.choose_paste(token, "markdown"))
  assert_eq(session.view().snapshot.document.leaves().map(leaf => leaf.kind), [
    Heading(1),
    BulletedList,
  ])
  session.dispatch(Undo)
  assert_eq(session.view().snapshot.document.plain_text(), "")
}

///|
test "a peer replacing the pasted characters with identical text invalidates paste choices" {
  let a = Session::new(client_id=7893UL, initial={
    blocks: [@core.Block::paragraph("p", "base")],
  }).unwrap()
  let b = Session::join(client_id=7894UL, a.export_update()).unwrap()
  a.dispatch(Select(4, 4))
  a.dispatch(Insert(" prior"))
  a.dispatch(PasteText("**bold**"))
  let token = a.prepare_paste_choice((10, 10), plain="bold")
  exchange(a, b)
  assert_true(a.paste_choice_valid(token))
  let original = a.view().snapshot
  b.dispatch(Select(10, 10))
  b.dispatch(Insert("**bold**"))
  b.dispatch(Replace(18, 26, ""))
  exchange(a, b)
  assert_eq(a.view().snapshot, original)
  assert_false(a.paste_choice_valid(token))
  assert_false(a.choose_paste(token, "plain"))
  assert_eq(a.view().snapshot.document.plain_text(), "base prior**bold**")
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

///|
test "rich paste preserves an untouched historical quote fragment across a removed gap" {
  let a = Session::new(client_id=751UL, initial={
    blocks: [
      Quote("q", [
        @core.Block::paragraph("a", "A"),
        @core.Block::paragraph("b", "B"),
      ]),
      @core.Block::paragraph("gap", "C"),
    ],
  }).unwrap()
  defer a.destroy()
  // This order-only history represents a quote split by concurrent ordering
  // and membership changes. Projection must not repair it during import.
  a.store.commit([MoveTextBlock("gap", "a", true)], a.view().snapshot.selection)
  a.dispatch(Select(0, 0))
  let before = a.view().snapshot.document
  assert_eq(before.plain_text(), "A\nC\nB")
  assert_true(before.quote_paths()["a"] != before.quote_paths()["b"])
  let b = Session::join(client_id=752UL, a.export_update()).unwrap()
  defer b.destroy()
  a.dispatch(Select(1, 3))
  let fragment : @core.Fragment = {
    version: 1,
    open_start: true,
    open_end: true,
    blocks: [Text("clip", Paragraph, [{ text: "X", marks: [Bold], }])],
  }
  let expected = a.state.apply(PasteFragment(fragment)).snapshot()
  a.dispatch(PasteFragment(fragment))
  assert_eq(a.view().snapshot.document, expected.document)
  assert_eq(
    a.view().snapshot.document.quote_paths()["b"],
    before.quote_paths()["b"],
  )
  exchange(a, b)
  a.dispatch(Undo)
  exchange(a, b)
  assert_eq(a.view().snapshot.document, before)
  a.dispatch(Redo)
  exchange(a, b)
  assert_eq(a.view().snapshot.document, expected.document)
}

///|
test "editing into a projected quote fragment adopts its visible ancestry" {
  for nested in [false, true] {
    let quoted : @core.Block = if nested {
      Quote("outer", [
        Quote("q", [
          @core.Block::paragraph("a", "A"),
          @core.Block::paragraph("b", "B"),
        ]),
      ])
    } else {
      Quote("q", [
        @core.Block::paragraph("a", "A"),
        @core.Block::paragraph("b", "B"),
      ])
    }
    let a = Session::new(client_id=761UL, initial={
      blocks: [quoted, @core.Block::paragraph("gap", "C")],
    }).unwrap()
    defer a.destroy()
    a.store.commit(
      [MoveTextBlock("gap", "a", true)],
      a.view().snapshot.selection,
    )
    a.dispatch(Select(0, 0))
    let before = a.view().snapshot.document
    let b = Session::join(client_id=762UL, a.export_update()).unwrap()
    defer b.destroy()
    let expected = a.state.apply(MoveBlock("gap", "b", true)).snapshot().document
    a.dispatch(MoveBlock("gap", "b", true))
    assert_eq(a.view().snapshot.document, expected)
    assert_eq(
      a.view().snapshot.document.quote_paths()["gap"],
      a.view().snapshot.document.quote_paths()["b"],
    )
    exchange(a, b)
    a.dispatch(Undo)
    exchange(a, b)
    assert_eq(a.view().snapshot.document, before)
  }
}

///|
test "plain paste preserves quote fragments and inline edits do not materialize unrelated paths" {
  let a = Session::new(client_id=771UL, initial={
    blocks: [
      Quote("q", [
        @core.Block::paragraph("a", "Alpha"),
        @core.Block::paragraph("b", "Beta"),
      ]),
      @core.Block::paragraph("gap", "Gap"),
    ],
  }).unwrap()
  defer a.destroy()
  a.store.commit([MoveTextBlock("gap", "a", true)], a.view().snapshot.selection)
  a.dispatch(Select(0, 0))
  let before = a.view().snapshot.document
  let paths = before.quote_paths()
  let raw_paths = ordered_entries(a.store).map(item => item.path)
  a.dispatch(Select(1, 1))
  a.dispatch(PasteText("x"))
  assert_eq(ordered_entries(a.store).map(item => item.path), raw_paths)
  a.dispatch(Undo)
  a.dispatch(Select(5, 9))
  let expected = a.state.apply(PasteText("replacement\nnext")).snapshot().document
  a.dispatch(PasteText("replacement\nnext"))
  assert_eq(a.view().snapshot.document, expected)
  assert_eq(a.view().snapshot.document.quote_paths()["b"], paths["b"])
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, before)
  assert_eq(ordered_entries(a.store).map(item => item.path), raw_paths)
}

///|
test "mixed clipboard traces retain local plans and converge through remote undo" {
  // Bound retained CRDT history as well as visible leaves: use fresh peers
  // across five deterministic schedules, totaling 360 local commands.
  for scenario in 0..<5 {
    let a = Session::new(client_id=741UL, initial={
      blocks: rich_clipboard().blocks,
    }).unwrap()
    defer a.destroy()
    let b = Session::join(client_id=742UL, a.export_update()).unwrap()
    defer b.destroy()
    let mut seed = 997 + scenario * 19
    fn random(limit : Int32) -> Int32 {
      seed = (seed * 251 + 17) % 65521
      seed % limit
    }
    for round in 0..<12 {
      for peer in [a, b] {
        for _ in 0..<3 {
          let snapshot = peer.view().snapshot
          let leaves = snapshot.document.leaves()
          let first = leaves[random(leaves.length())]
          let last = leaves[random(leaves.length())]
          let start = first.start + random(first.text.length() + 1)
          let end = if random(3) == 0 {
            start
          } else {
            last.start + random(last.text.length() + 1)
          }
          peer.dispatch(Select(start, end))
          let copied = peer.view().snapshot
            .fragment()
            .unwrap_or(rich_clipboard())
          let fragment = if random(2) == 0 {
            copied
          } else {
            {
              ..rich_clipboard(),
              open_start: random(2) == 0,
              open_end: random(2) == 0,
            }
          }
          let command : @core.Command = match random(12) {
            0 | 1 | 2 | 3 => PasteFragment(fragment)
            4 => PasteText("plain\ntext")
            5 => DeleteBlock(first.id)
            6 => MoveBlock(first.id, last.id, random(2) == 0)
            7 => ToggleQuote
            8 => SetKind(NumberedList)
            9 => IndentList
            10 => OutdentList
            _ => ToggleMark(Italic)
          }
          // Keep this a bounded correctness trace rather than a growing-document
          // benchmark. Dedicated cases above retain the minimized regressions.
          let command : @core.Command = if leaves.length() > 24 {
            peer.dispatch(Select(0, snapshot.document.plain_text().length()))
            PasteFragment(rich_clipboard())
          } else {
            command
          }
          let expected = peer.state.apply(command).snapshot()
          peer.dispatch(command)
          assert_eq(peer.view().snapshot.document, expected.document)
          assert_eq(peer.view().snapshot.selection, expected.selection)
          assert_eq(peer.view().snapshot.document.validate(), None)
        }
      }
      exchange(a, b)
      if round % 5 == 0 {
        a.dispatch(Undo)
        b.dispatch(Undo)
        exchange(a, b)
      }
      if round % 7 == 0 {
        a.dispatch(Redo)
        b.dispatch(Redo)
        exchange(a, b)
      }
    }
  }
}
