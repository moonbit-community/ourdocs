///|
test "todo completion commutes with concurrent text edits and indentation" {
  let a = Session::new(client_id=1801UL, initial={
    blocks: [
      Text("a", @core.Todo(false, 0), [{ text: "First", marks: [Bold], }]),
      Text("b", Todo(false, 0), [{ text: "Second", marks: [], }]),
    ],
  }).unwrap()
  defer a.destroy()
  let b = Session::join(client_id=1802UL, a.export_update()).unwrap()
  defer b.destroy()
  a.dispatch(SetTodoChecked("b", true))
  b.dispatch_group([Select(6, 6), IndentList, Insert("Remote ")])
  exchange(a, b)
  assert_eq(a.view().snapshot.document.leaves()[1].kind, @core.Todo(true, 1))
  assert_eq(a.view().snapshot.document.leaves()[1].text, "Remote Second")
  assert_eq(a.required_schema(), 9)
  a.dispatch(Undo)
  b.receive(a.export_update()).unwrap()
  assert_eq(a.view().snapshot.document.leaves()[1].kind, @core.Todo(false, 1))
  assert_eq(a.view().snapshot.document.leaves()[1].text, "Remote Second")
  a.dispatch(Redo)
  b.receive(a.export_update()).unwrap()
  assert_eq(a.view().snapshot.document, b.view().snapshot.document)
  let reloaded = Session::join(client_id=1803UL, a.export_update()).unwrap()
  defer reloaded.destroy()
  assert_eq(reloaded.view().snapshot.document, a.view().snapshot.document)
}

///|
test "todo Enter split uses unchecked state in physical and ordered storage" {
  for ordered in [false, true] {
    let a = Session::new(client_id=1811UL, initial={
      blocks: [
        Text("a", @core.Todo(true, 0), [{ text: "Task body", marks: [], }]),
        @core.Block::paragraph("b", "After"),
      ],
    }).unwrap()
    defer a.destroy()
    if ordered {
      a.dispatch(MoveBlockTo("b", Before("a")))
    }
    let initial = a.view().snapshot.document
    let leaf = initial
      .leaves()
      .iter()
      .find_first(leaf => leaf.id == "a")
      .unwrap()
    a.dispatch_group([Select(leaf.start + 4, leaf.start + 4), Insert("\n")])
    let tasks = a.view().snapshot.document
      .leaves()
      .filter(leaf => leaf.kind is Todo(_, _))
    assert_eq(tasks.map(leaf => leaf.kind), [
      @core.Todo(true, 0),
      Todo(false, 0),
    ])
    assert_eq(tasks.map(leaf => leaf.text), ["Task", " body"])
    a.dispatch(Undo)
    assert_eq(a.view().snapshot.document, initial)
    a.dispatch(Redo)
    assert_eq(a.view().snapshot.document.validate(), None)
  }
}

///|
test "task Markdown undo restores the original kind and complete prefix before redoing" {
  for kind in [@core.Paragraph, Heading(2), BulletedList, NestedList(true, 1)] {
    for (source, checked) in [("[ ] ", false), ("[x] ", true)] {
      let a = Session::new(client_id=1821UL, initial={
        blocks: [
          Text("parent", NumberedList, [{ text: "P", marks: [], }]),
          Text("item", kind, [{ text: "Keep", marks: [Bold], }]),
        ],
      }).unwrap()
      defer a.destroy()
      let b = Session::join(client_id=1822UL, a.export_update()).unwrap()
      defer b.destroy()
      a.dispatch(Select(2, 2))
      for ch in source {
        a.dispatch(Insert(ch.to_string()))
      }
      let converted = a.view().snapshot.document
      let leaf = converted.leaves()[1]
      assert_eq(leaf.kind, @core.Todo(checked, kind.list_depth()))
      assert_eq(leaf.text, "Keep")
      assert_eq(leaf.id, "item")
      assert_eq(leaf.runs[0].marks, [Bold])
      exchange(a, b)
      assert_eq(b.view().snapshot.document, converted)
      a.dispatch(Undo)
      let raw = a.view().snapshot.document.leaves()[1]
      assert_eq(raw.kind, kind)
      assert_eq(raw.text, source + "Keep")
      a.dispatch(Redo)
      exchange(a, b)
      assert_eq(a.view().snapshot.document, converted)
      assert_eq(b.view().snapshot.document, converted)
    }
  }
}

///|
test "todo deadline is independent of text, completion, and continuation" {
  let due : @core.TodoDue = {
    date: "2028-02-29",
    time: "",
    zone: "Asia/Shanghai",
    epoch_seconds: None,
  }
  let a = Session::new(client_id=1831UL, initial={
    blocks: [Text("a", @core.Todo(false, 0), [{ text: "Draft", marks: [], }])],
  }).unwrap()
  defer a.destroy()
  let b = Session::join(client_id=1832UL, a.export_update()).unwrap()
  defer b.destroy()
  a.dispatch(SetTodoDue("a", Some(due)))
  b.dispatch_group([SetTodoChecked("a", true), Select(5, 5), Insert(" report")])
  exchange(a, b)
  assert_eq(a.required_schema(), 12)
  let leaf = a.view().snapshot.document.leaves()[0]
  assert_eq(leaf.kind, @core.ScheduledTodo(true, 0, due))
  assert_eq(leaf.text, "Draft report")
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document.leaves()[0].kind, @core.Todo(true, 0))
  a.dispatch(Redo)
  a.dispatch_group([Select(5, 5), Insert("\n")])
  let tasks = a.view().snapshot.document.leaves()
  assert_eq(tasks.map(task => task.kind), [
    @core.ScheduledTodo(true, 0, due),
    Todo(false, 0),
  ])
  let restored = Session::join(client_id=1833UL, a.export_update()).unwrap()
  defer restored.destroy()
  assert_eq(restored.view().snapshot.document, a.view().snapshot.document)
}
