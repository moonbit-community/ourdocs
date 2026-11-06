///|
test "nested list commands synchronize undo and retain independent type and depth attributes" {
  for (first, second) in [(801UL, 802UL), (802UL, 801UL)] {
    let a = Session::new(client_id=first, initial={
      blocks: [
        Text("a", NumberedList, [{ text: "Alpha", marks: [Bold], }]),
        Text("b", NumberedList, [{ text: "Bravo", marks: [], }]),
        Text("c", NumberedList, [{ text: "Charlie", marks: [], }]),
      ],
    }).unwrap()
    defer a.destroy()
    let b = Session::join(client_id=second, a.export_update()).unwrap()
    defer b.destroy()
    a.dispatch_group([Select(6, 6), IndentList])
    b.dispatch_group([Select(6, 6), SetKind(BulletedList), Insert("Remote ")])
    exchange(a, b)
    assert_eq(
      a.view().snapshot.document.leaves()[1].kind,
      @core.NestedList(false, 1),
    )
    assert_eq(a.required_schema(), 4)
    assert_eq(
      a.view().snapshot.document.plain_text(),
      "Alpha\nRemote Bravo\nCharlie",
    )
    a.dispatch(Undo)
    b.receive(a.export_update()).unwrap()
    assert_eq(a.view().snapshot.document.leaves()[1].kind, @core.BulletedList)
    assert_eq(a.view().snapshot.document, b.view().snapshot.document)
    a.dispatch(Redo)
    b.receive(a.export_update()).unwrap()
    a.dispatch(DuplicateBlock("a"))
    b.receive(a.export_update()).unwrap()
    assert_eq(
      a.view().snapshot.document.plain_text(),
      "Alpha\nRemote Bravo\nAlpha\nRemote Bravo\nCharlie",
    )
    assert_eq(a.view().snapshot.document, b.view().snapshot.document)
    a.dispatch(Undo)
    b.receive(a.export_update()).unwrap()
    a.dispatch(MoveBlock("a", "c", true))
    b.dispatch_group([Select(6, 6), Insert("Edit ")])
    exchange(a, b)
    assert_eq(
      a.view().snapshot.document.plain_text(),
      "Charlie\nAlpha\nEdit Remote Bravo",
    )
    assert_eq(
      a.view().snapshot.document.leaves().map(leaf => leaf.kind.list_depth()),
      [0, 0, 1],
    )
    assert_eq(a.view().snapshot.document, b.view().snapshot.document)
    a.dispatch(DeleteBlock("a"))
    b.receive(a.export_update()).unwrap()
    assert_eq(a.view().snapshot.document.plain_text(), "Charlie")
    a.dispatch(Undo)
    b.receive(a.export_update()).unwrap()
    assert_eq(
      a.view().snapshot.document.plain_text(),
      "Charlie\nAlpha\nEdit Remote Bravo",
    )
    assert_eq(a.view().snapshot.document, b.view().snapshot.document)
  }
}

///|
test "restoring deleted rich list markers preserves remote formatting" {
  let a = Session::new(client_id=901UL, initial={
    blocks: [
      Text("a", NumberedList, [{ text: "Alpha", marks: [Bold], }]),
      Text("b", NestedList(true, 1), [{ text: "Bravo", marks: [], }]),
      Text("c", NumberedList, [{ text: "Charlie", marks: [], }]),
    ],
  }).unwrap()
  defer a.destroy()
  let b = Session::join(client_id=902UL, a.export_update()).unwrap()
  defer b.destroy()
  a.dispatch(DeleteBlock("a"))
  b.receive(a.export_update()).unwrap()
  a.dispatch(Undo)
  b.receive(a.export_update()).unwrap()
  assert_eq(a.view().snapshot.document, b.view().snapshot.document)
}

///|
test "indentation remains editable after a parent disappears from a list run" {
  let a = Session::new(client_id=911UL, initial={
    blocks: [
      Text("a", NumberedList, [{ text: "A", marks: [], }]),
      Text("b", NestedList(true, 1), [{ text: "B", marks: [], }]),
      Text("c", NestedList(true, 1), [{ text: "C", marks: [], }]),
    ],
  }).unwrap()
  defer a.destroy()
  let b = Session::join(client_id=912UL, a.export_update()).unwrap()
  defer b.destroy()
  // Model a remote parent removal concurrent with children being retained.
  a.store.commit([RemoveTextBlock("a")], a.view().snapshot.selection)
  a.dispatch(Select(0, 0))
  b.receive(a.export_update()).unwrap()
  let before = a.view().snapshot.document
  assert_eq(before.leaves().map(leaf => leaf.kind.list_depth()), [0, 0])
  a.dispatch_group([Select(2, 2), IndentList])
  b.receive(a.export_update()).unwrap()
  assert_eq(
    a.view().snapshot.document.leaves().map(leaf => leaf.kind.list_depth()),
    [0, 1],
  )
  assert_eq(a.view().snapshot.document, b.view().snapshot.document)
  a.dispatch(Undo)
  b.receive(a.export_update()).unwrap()
  assert_eq(a.view().snapshot.document, before)
  assert_eq(a.view().snapshot.document, b.view().snapshot.document)
}

///|
test "concurrent nested list traces converge and match every local command projection" {
  let a = Session::new(client_id=921UL, initial={
    blocks: [
      Text("a", NumberedList, [{ text: "Alpha", marks: [Bold], }]),
      Text("b", NestedList(true, 1), [{ text: "Bravo", marks: [], }]),
      Text("c", NestedList(false, 2), [{ text: "Charlie", marks: [], }]),
      Text("d", NumberedList, [{ text: "Delta", marks: [], }]),
    ],
  }).unwrap()
  defer a.destroy()
  let b = Session::join(client_id=922UL, a.export_update()).unwrap()
  defer b.destroy()
  let mut seed = 113
  fn random(limit : Int32) -> Int32 {
    seed = (seed * 251 + 17) % 65521
    seed % limit
  }
  for round in 0..<40 {
    for peer in [a, b] {
      for _ in 0..<3 {
        let snapshot = peer.view().snapshot
        let leaves = snapshot.document.leaves()
        let index = random(leaves.length())
        let leaf = leaves[index]
        let offset = leaf.start + random(leaf.text.length() + 1)
        peer.dispatch(Select(offset, offset))
        let command : @core.Command = match random(12) {
          0 => IndentList
          1 => OutdentList
          2 => SetKind(BulletedList)
          3 => SetKind(NumberedList)
          4 => Insert("x")
          5 => Insert("\n")
          6 => Backspace
          7 => ToggleMark(Bold)
          8 =>
            MoveBlock(
              leaf.id,
              leaves[random(leaves.length())].id,
              random(2) == 0,
            )
          9 if leaves.length() < 20 => DuplicateBlock(leaf.id)
          10 => DeleteBlock(leaf.id)
          _ => Insert("\u2028")
        }
        let expected = peer.state.apply(command).snapshot().document
        peer.dispatch(command)
        assert_eq(peer.view().snapshot.document, expected)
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
