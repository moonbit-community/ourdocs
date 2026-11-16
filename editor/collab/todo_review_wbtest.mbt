///|
test "todo review keeps every local command projection consistent with storage" {
  for seed in [1U, 71U, 9001U, 18221U] {
    let a = Session::new(client_id=1901UL, initial={
      blocks: [
        Text("a", @core.Todo(true, 0), [{ text: "Alpha", marks: [Bold], }]),
        Text("b", Todo(false, 1), [{ text: "Bravo", marks: [], }]),
        Text("c", Todo(false, 0), [{ text: "Charlie", marks: [], }]),
        @core.Block::paragraph("p", "After"),
      ],
    }).unwrap()
    defer a.destroy()
    let mut random = seed
    fn next(limit : Int32) -> Int32 {
      random = random * 1664525U + 1013904223U
      (random % limit.reinterpret_as_uint()).reinterpret_as_int()
    }
    for index in 0..<60 {
      let before = a.view().snapshot.document
      let leaves = before.leaves()
      let leaf = leaves[next(leaves.length())]
      let point = leaf.start + next(leaf.text.length() + 1)
      a.dispatch(Select(point, point))
      let target = leaves[next(leaves.length())]
      let command : @core.Command = match next(12) {
        0 => Insert("x")
        1 => Insert("\n")
        2 => SetTodoChecked(leaf.id, next(2) == 0)
        3 => SetKind(Todo(next(2) == 0, 0))
        4 => SetKind(BulletedList)
        5 => IndentList
        6 => OutdentList
        7 => Backspace
        8 => DuplicateBlock(leaf.id)
        9 => DeleteBlock(leaf.id)
        10 => MoveBlockTo(leaf.id, After(target.id))
        _ => ToggleMark(Italic)
      }
      let planned = a.state.apply(command).snapshot().document
      a.dispatch(command)
      assert_eq(
        a.view().snapshot.document,
        planned,
        msg="seed=\{seed}, step=\{index}",
      )
      assert_eq(a.view().snapshot.document.validate(), None)
      if index % 15 == 0 {
        let b = Session::join(client_id=1902UL, a.export_update()).unwrap()
        assert_eq(b.view().snapshot.document, a.view().snapshot.document)
        b.destroy()
      }
    }
  }
}

///|
test "task shortcut provenance ends on focus loss and history navigation" {
  for interruption in ["blur", "undo-redo"] {
    let a = Session::new(client_id=1911UL, initial=@core.Document::empty()).unwrap()
    defer a.destroy()
    a.set_focused(true)
    a.dispatch(Insert("-"))
    a.dispatch(Insert(" "))
    if interruption == "blur" {
      a.set_focused(false)
      a.set_focused(true)
    } else {
      a.dispatch(Undo)
      a.dispatch(Redo)
    }
    for ch in "[x] " {
      a.dispatch(Insert(ch.to_string()))
    }
    assert_eq(a.view().snapshot.document.leaves()[0].kind, @core.BulletedList)
    assert_eq(a.view().snapshot.document.plain_text(), "[x] ")
  }
}

///|
test "remote content cannot complete a locally armed task shortcut" {
  let a = Session::new(client_id=1921UL, initial=@core.Document::empty()).unwrap()
  defer a.destroy()
  for ch in "- " {
    a.dispatch(Insert(ch.to_string()))
  }
  let b = Session::join(client_id=1922UL, a.export_update()).unwrap()
  defer b.destroy()
  b.dispatch(Insert("[x]"))
  a.receive(b.export_update()).unwrap()
  a.dispatch(Insert(" "))
  assert_eq(a.view().snapshot.document.leaves()[0].kind, @core.BulletedList)
}

///|
test "remote task prefix edits end local shortcut recognition" {
  let a = Session::new(client_id=1931UL, initial=@core.Document::empty()).unwrap()
  defer a.destroy()
  for ch in "- [ ]" {
    a.dispatch(Insert(ch.to_string()))
  }
  let b = Session::join(client_id=1932UL, a.export_update()).unwrap()
  defer b.destroy()
  b.dispatch(Select(1, 2))
  b.dispatch(Insert("x"))
  a.receive(b.export_update()).unwrap()
  assert_eq(a.view().snapshot.selection.focus.offset, 3)
  a.dispatch(Insert(" "))
  assert_eq(a.view().snapshot.document.leaves()[0].kind, @core.BulletedList)
  assert_eq(a.view().snapshot.document.plain_text(), "[x] ")
}

///|
test "unrelated remote edits and duplicate updates preserve a local task prefix" {
  let a = Session::new(client_id=1941UL, initial={
    blocks: [
      @core.Block::paragraph("a", ""),
      @core.Block::paragraph("b", "Other block"),
    ],
  }).unwrap()
  defer a.destroy()
  for ch in "- [x]" {
    a.dispatch(Insert(ch.to_string()))
  }
  let b = Session::join(client_id=1942UL, a.export_update()).unwrap()
  defer b.destroy()
  b.dispatch(Select(4, 4))
  b.dispatch(Insert("Remote "))
  let update = b.export_update()
  a.receive(update).unwrap()
  a.receive(update).unwrap()
  a.dispatch(Insert(" "))
  assert_eq(a.view().snapshot.document.leaves()[0].kind, @core.Todo(true, 0))
  assert_eq(a.view().snapshot.document.leaves()[1].text, "Remote Other block")
}
