///|
fn ids(session : Session) -> Array[String] {
  session.view().snapshot.document.leaves().map(leaf => leaf.id)
}

///|
test "moving preserves IDs rich text selections and local undo" {
  let (a, b) = pair()
  defer a.destroy()
  defer b.destroy()
  let initial = a.view().snapshot.document
  a.dispatch(Select(7, 9))
  let anchors = a.selection_anchors()
  a.dispatch(MoveBlock("b", "a", false))
  assert_eq(ids(a), ["b", "a", "c"])
  assert_eq(a.view().snapshot.document.leaves()[0].text, "world")
  assert_eq(a.view().snapshot.document.leaves()[0].runs[0].marks, [Bold])
  assert_eq(
    a.resolve_selection(anchors.0, anchors.1).unwrap().anchor.block,
    "b",
  )
  b.receive(a.export_update()).unwrap()
  assert_eq(b.view().snapshot.document, a.view().snapshot.document)
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, initial)
  a.dispatch(Redo)
  assert_eq(ids(a), ["b", "a", "c"])
}

///|
test "concurrent moves and text edits retain each character and converge in either delivery order" {
  let (a, b) = pair()
  defer a.destroy()
  defer b.destroy()
  a.dispatch(MoveBlock("a", "c", true))
  b.dispatch(Select(2, 2))
  b.dispatch(Insert("remote"))
  b.dispatch(MoveBlock("c", "b", false))
  exchange(a, b)
  assert_eq(a.view().snapshot.document.leaves().length(), 3)
  assert_true(a.view().snapshot.document.plain_text().contains("Heremotello"))
  a.dispatch(Undo)
  b.receive(a.export_update()).unwrap()
  assert_eq(a.view().snapshot.document, b.view().snapshot.document)
}

///|
test "editing splitting duplicating and joining use logical order after movement" {
  let (a, b) = pair()
  defer a.destroy()
  defer b.destroy()
  a.dispatch(MoveBlock("a", "c", true))
  assert_eq(ids(a), ["b", "c", "a"])
  a.dispatch(Select(1, 8))
  a.dispatch(ToggleMark(Italic))
  a.dispatch(Replace(2, 9, "JOIN"))
  assert_eq(a.view().snapshot.document.plain_text(), "woJOINt\nHello")
  assert_eq(ids(a), ["b", "a"])
  b.receive(a.export_update()).unwrap()
  assert_eq(a.view().snapshot.document, b.view().snapshot.document)
  a.dispatch(Select(2, 2))
  a.dispatch(Insert("\n"))
  assert_eq(a.view().snapshot.document.plain_text(), "wo\nJOINt\nHello")
  let new_id = ids(a)[1]
  a.dispatch(DuplicateBlock(new_id))
  assert_eq(a.view().snapshot.document.plain_text(), "wo\nJOINt\nJOINt\nHello")
  exchange(a, b)
}

///|
test "moving into a quote adopts destination ancestry and deleted anchors remain stable" {
  let (a, b) = pair()
  defer a.destroy()
  defer b.destroy()
  a.dispatch(MoveBlock("a", "b", false))
  assert_eq(a.view().snapshot.document.quote_paths()["a"], ["q"])
  a.dispatch(MoveBlock("b", "c", true))
  a.dispatch(DeleteBlock("c"))
  assert_eq(ids(a), ["a", "b"])
  exchange(a, b)
}

///|
test "cross-order merging retains concurrent suffix edits and relative anchors" {
  let (a, b) = pair()
  defer a.destroy()
  defer b.destroy()
  a.dispatch(MoveBlock("a", "c", true))
  b.receive(a.export_update()).unwrap()
  b.dispatch(Select(9, 9))
  b.dispatch(Insert("REMOTE"))
  let sticky = b.selection_anchors()
  a.dispatch(Replace(2, 8, "JOIN"))
  exchange(a, b)
  assert_eq(a.view().snapshot.document.plain_text(), "woJOINsREMOTEt\nHello")
  let position = a.resolve_selection(sticky.0, sticky.1).unwrap()
  assert_eq(position.focus.block, "b")
  a.dispatch(MoveBlock("b", "a", true))
  exchange(a, b)
  assert_eq(a.view().snapshot.document.plain_text(), "Hello\nwoJOINsREMOTEt")
  a.dispatch(Select(7, 15))
  a.dispatch(ToggleMark(Code))
  exchange(a, b)
  a.dispatch(Undo)
  a.dispatch(Undo)
  exchange(a, b)
  assert_eq(a.view().snapshot.document.plain_text(), "woJOINsREMOTEt\nHello")
}

///|
test "replacing an ordered body retires the selected markers without losing remote text or undo" {
  let (a, b) = pair()
  defer a.destroy()
  defer b.destroy()
  a.dispatch(MoveBlock("b", "c", true))
  exchange(a, b)
  let before = a.view().snapshot.document
  let last = before.leaves().last().unwrap()
  b.dispatch(Replace(last.start + 2, last.start + 2, "REMOTE"))
  a.dispatch(Replace(0, before.plain_text().length(), ""))
  assert_eq(ids(a), ["a"])
  assert_eq(entries(a.store).length(), 1)
  exchange(a, b)
  assert_eq(a.view().snapshot.document.plain_text(), "REMOTE")
  a.dispatch(Undo)
  exchange(a, b)
  assert_eq(ids(a), before.leaves().map(leaf => leaf.id))
  assert_true(a.view().snapshot.document.plain_text().contains("woREMOTErld"))
}

///|
test "same-block concurrent moves resolve deterministically without duplicating identities" {
  let (a, b) = pair()
  defer a.destroy()
  defer b.destroy()
  a.dispatch(MoveBlock("a", "b", true))
  b.dispatch(MoveBlock("a", "c", true))
  exchange(a, b)
  let ids = ids(a)
  assert_eq(ids.length(), 3)
  assert_eq(ids.filter(id => id == "a").length(), 1)
  a.dispatch(DeleteBlock("a"))
  exchange(a, b)
  assert_eq(a.view().snapshot.document.leaves().length(), 2)
}

///|
test "splitting a merged block retains suffix fragments physically before its prefix" {
  let (a, b) = pair()
  defer a.destroy()
  defer b.destroy()
  a.dispatch(MoveBlock("c", "a", false))
  a.dispatch(Replace(2, 7, ""))
  assert_eq(a.view().snapshot.document.plain_text(), "lallo\nworld")
  a.dispatch(Select(2, 2))
  a.dispatch(Insert("\n"))
  assert_eq(a.view().snapshot.document.plain_text(), "la\nllo\nworld")
  exchange(a, b)
  a.dispatch(Undo)
  exchange(a, b)
  assert_eq(a.view().snapshot.document.plain_text(), "lallo\nworld")
}

///|
test "mixed sorted editing agrees with pure domain operations" {
  let (a, b) = pair()
  defer a.destroy()
  defer b.destroy()
  for i in 0..<100 {
    let doc = a.view().snapshot.document
    let leaves = doc.leaves()
    let length = doc.plain_text().length()
    let start = i * 7 % (length + 1)
    let end = (start + 1 + i % 9).min(length)
    let command : @core.Command = match i % 8 {
      0 => MoveBlock(leaves.last().unwrap().id, leaves[0].id, false)
      1 => Replace(start, end, "xy")
      2 => Replace(start, start, "\n")
      3 => MoveBlock(leaves[0].id, leaves.last().unwrap().id, true)
      4 => DuplicateBlock(leaves[i * 3 % leaves.length()].id)
      5 => Replace(start, end, "q\nr")
      6 => DeleteBlock(leaves[i * 3 % leaves.length()].id)
      _ => Replace(start, end, "")
    }
    let expected = a.state.apply(command).snapshot().document
    a.dispatch(command)
    assert_eq(a.view().snapshot.document, expected, msg="step \{i}")
    exchange(a, b)
  }
}

///|
test "remote fragments remain editable after undo removes the first ordering basis" {
  let (a, b) = pair()
  defer a.destroy()
  defer b.destroy()
  a.dispatch(MoveBlock("a", "c", true))
  b.receive(a.export_update()).unwrap()
  let leaves = b.view().snapshot.document.leaves()
  b.dispatch(Replace(leaves[1].start + 2, leaves[2].start + 2, "JOIN"))
  a.dispatch(Undo)
  exchange(a, b)
  assert_eq(a.store.order.length(), 0)
  assert_true(a.has_block_order())
  let commands : Array[@core.Command] = [
    Replace(1, 1, "\n"),
    Replace(1, 4, "NEXT"),
    DuplicateBlock("c"),
  ]
  for command in commands {
    let expected = a.state.apply(command).snapshot().document
    a.dispatch(command)
    assert_eq(a.view().snapshot.document, expected)
    exchange(a, b)
  }
}

///|
test "interleaved concurrent moves joins splits and deletes keep a valid convergent projection" {
  let (a, b) = pair()
  defer a.destroy()
  defer b.destroy()
  for i in 0..<50 {
    for n, session in [a, b] {
      let doc = session.view().snapshot.document
      let leaves = doc.leaves()
      let length = doc.plain_text().length()
      let start = (i * 7 + n * 3) % (length + 1)
      let command : @core.Command = match (i + n) % 6 {
        0 => MoveBlock(leaves.last().unwrap().id, leaves[0].id, false)
        1 => Replace(start, (start + 4).min(length), "\nR")
        2 => DuplicateBlock(leaves[0].id)
        3 => Replace(start, (start + 5).min(length), "")
        4 => MoveBlock(leaves[0].id, leaves.last().unwrap().id, true)
        _ => DeleteBlock(leaves[leaves.length() / 2].id)
      }
      let expected = session.state.apply(command).snapshot().document
      session.dispatch(command)
      assert_eq(
        session.view().snapshot.document,
        expected,
        msg="step \{i} peer \{n}",
      )
    }
    exchange(a, b)
    assert_eq(a.view().snapshot.document.validate(), None)
  }
}

///|
test "Enter inside a heading keeps its type and marks through replication and undo" {
  for ordered in [false, true] {
    for
      (start, end, prefix, suffix) in [
        (0, 0, "", "Alpha"),
        (2, 2, "Al", "pha"),
        (1, 3, "A", "ha"),
        (5, 5, "Alpha", ""),
      ] {
      let a = Session::new(client_id=611UL, initial={
        blocks: [
          Text("heading", Heading(2), [{ text: "Alpha", marks: [Bold], }]),
          @core.Block::paragraph("next", "Bravo"),
        ],
      }).unwrap()
      defer a.destroy()
      if ordered {
        a.dispatch(MoveBlock("heading", "next", true))
      }
      let initial = a.view().snapshot.document
      let heading = initial
        .leaves()
        .iter()
        .find_first(leaf => leaf.id == "heading")
        .unwrap()
      let b = Session::join(client_id=612UL, a.export_update()).unwrap()
      defer b.destroy()
      a.dispatch_group([
        Select(heading.start + start, heading.start + end),
        Insert("\n"),
      ])
      let { document, selection, .. } = a.view().snapshot
      let leaves = document.leaves()
      let index = leaves.search_by(leaf => leaf.id == "heading").unwrap()
      let continuation = leaves[index + 1]
      assert_eq((leaves[index].kind, leaves[index].text), (Heading(2), prefix))
      assert_eq(continuation.text, suffix)
      if suffix.is_empty() {
        assert_eq(continuation.kind, Paragraph)
      } else {
        assert_eq(continuation.kind, Heading(2))
        assert_eq(continuation.runs[0].marks, [Bold])
      }
      assert_eq(selection.focus, { block: continuation.id, offset: 0, })
      b.receive(a.export_update()).unwrap()
      assert_eq(b.view().snapshot.document, document)
      a.dispatch(Undo)
      assert_eq(a.view().snapshot.document, initial)
      a.dispatch(Redo)
      assert_eq(a.view().snapshot.document, document)
    }
  }
}
