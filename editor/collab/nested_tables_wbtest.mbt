///|
fn nested_table_fixture() -> (Session, String, String) raise {
  let session = table_fixture()
  let before = session.view().snapshot.document
  let outer = before.blocks[0].id()
  session.dispatch(InsertTable("b0", true))
  let source = session.view().snapshot.document.blocks[1].id()
  let cell = before.block_leaves(outer)[0].id
  let command = @core.Command::MoveBlockTo(source, Before(cell))
  let planned = @core.State::new(session.view().snapshot.document)
    .unwrap()
    .apply(command)
    .snapshot().document
  session.dispatch(command)
  assert_eq(session.view().snapshot.document, planned)
  assert_eq(
    planned.table_location(source),
    Some(
      (
        outer,
        before.table(outer).unwrap().rows[0],
        before.table(outer).unwrap().columns[0].id,
      ),
    ),
  )
  (session, outer, source)
}

///|
test "nested tables move as independent subtrees with history and durable restoration" {
  let (a, outer, inner) = nested_table_fixture()
  defer a.destroy()
  let nested = a.view().snapshot.document
  assert_eq(nested.validate(), None)
  assert_eq(nested.table_definitions().length(), 2)
  let inner_data = nested.table(inner).unwrap()
  let first = nested.block_leaves(inner)[0].id
  assert_eq(
    nested.table_location(first),
    Some((inner, inner_data.rows[0], inner_data.columns[0].id)),
  )
  let at = nested.offset_of({ block: first, offset: 0, })
  a.dispatch(Select(at, at))
  a.dispatch(Insert("Nested 中文"))
  a.dispatch(TableAction(inner, ResizeColumn(inner_data.columns[0].id, 230)))
  let edited = a.view().snapshot.document
  assert_eq(edited.table(inner).unwrap().columns[0].width, 230)
  assert_eq(edited.table(outer).unwrap().columns[0].width, 160)
  let reload = Session::join(client_id=980UL, a.export_update()).unwrap()
  defer reload.destroy()
  assert_eq(reload.view().snapshot.document, edited)
  let bootstrap = Session::new(client_id=981UL, initial=edited).unwrap()
  defer bootstrap.destroy()
  assert_eq(bootstrap.view().snapshot.document, edited)
  a.dispatch(MoveBlockTo(inner, After(outer)))
  assert_eq(a.view().snapshot.document.table_location(inner), None)
  assert_eq(a.view().snapshot.document.blocks[1].id(), inner)
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, edited)
  a.dispatch(Redo)
  assert_eq(a.view().snapshot.document.blocks[1].id(), inner)
}

///|
test "nested table commands use the innermost cell and reject structural cycles" {
  let (a, outer, inner) = nested_table_fixture()
  defer a.destroy()
  let before = a.view().snapshot.document
  let data = before.table(inner).unwrap()
  let first = before.block_leaves(inner)[0].id
  let at = before.offset_of({ block: first, offset: 0, })
  a.dispatch(Select(at, at))
  a.dispatch(NavigateTable(false))
  assert_eq(
    a.view().snapshot.document.table_location(
      a.view().snapshot.selection.focus.block,
    ),
    Some((inner, data.rows[0], data.columns[1].id)),
  )
  a.dispatch(MoveBlockTo(outer, Before(inner)))
  assert_eq(a.view().snapshot.document, before)
  a.dispatch(MoveBlockTo(inner, Before(first)))
  assert_eq(a.view().snapshot.document, before)
  a.dispatch(InsertTable(first, false))
  let inserted = a.view().snapshot.document
  assert_eq(inserted.table_definitions().length(), 3)
  assert_eq(inserted.validate(), None)
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, before)
}

///|
test "nested table clipboard fill and duplication preserve independent identities" {
  let (a, outer, inner) = nested_table_fixture()
  defer a.destroy()
  let before = a.view().snapshot.document
  let data = before.table(outer).unwrap()
  let fragment = data
    .fragment(outer, [data.rows[0]], [data.columns[0].id])
    .unwrap()
  assert_true(fragment.validate())
  a.dispatch(
    PasteTableCells(outer, [data.rows[0]], [data.columns[1].id], fragment),
  )
  let pasted = a.view().snapshot.document
  assert_eq(pasted.validate(), None)
  assert_eq(pasted.table_definitions().length(), 3)
  assert_eq(pasted.table(inner), before.table(inner))
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, before)
  a.dispatch(
    FillTableCells(
      outer,
      data.rows[0],
      data.columns[0].id,
      [data.rows[0]],
      data.columns[:2].map(c => c.id),
    ),
  )
  assert_eq(a.view().snapshot.document.table_definitions().length(), 3)
  assert_eq(a.view().snapshot.document.validate(), None)
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, before)
  a.dispatch(DuplicateBlock(outer))
  let duplicated = a.view().snapshot.document
  assert_eq(duplicated.table_definitions().length(), 4)
  assert_eq(duplicated.validate(), None)
  let reload = Session::join(client_id=982UL, a.export_update()).unwrap()
  defer reload.destroy()
  assert_eq(reload.view().snapshot.document, duplicated)
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, before)
  let b = Session::new(client_id=983UL, initial=@core.Document::empty()).unwrap()
  defer b.destroy()
  b.dispatch(PasteFragment(fragment))
  assert_eq(b.view().snapshot.document.table_definitions().length(), 2)
  assert_eq(b.view().snapshot.document.validate(), None)
  let restored = Session::join(client_id=984UL, b.export_update()).unwrap()
  defer restored.destroy()
  assert_eq(restored.view().snapshot.document, b.view().snapshot.document)
}

///|
test "deleting a nested table or clearing its parent cell retains the cell scope" {
  let (a, outer, inner) = nested_table_fixture()
  defer a.destroy()
  let before = a.view().snapshot.document
  let data = before.table(outer).unwrap()
  a.dispatch(DeleteBlock(inner))
  let deleted = a.view().snapshot.document
  assert_eq(deleted.table_definitions().length(), 1)
  assert_eq(deleted.validate(), None)
  assert_false(
    deleted
    .table(outer)
    .unwrap()
    .cell(outer, data.rows[0], data.columns[0].id)
    .is_empty(),
  )
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, before)
  a.dispatch(ClearTableCells(outer, [data.rows[0]], [data.columns[0].id]))
  assert_eq(a.view().snapshot.document.table_definitions().length(), 1)
  assert_eq(a.view().snapshot.document.validate(), None)
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, before)
}

///|
test "container movement rebases deleted-axis history and remains undoable" {
  for deleted_row in [false, true] {
    let (a, outer, inner) = nested_table_fixture()
    defer a.destroy()
    let data = a.view().snapshot.document.table(inner).unwrap()
    let retired = if deleted_row { data.rows[0] } else { data.columns[0].id }
    a.dispatch(
      TableAction(
        inner,
        if deleted_row {
          DeleteRow(retired)
        } else {
          DeleteColumn(retired)
        },
      ),
    )
    let before = a.view().snapshot.document
    let hidden = entries(a.store)
      .filter(item => {
        item.path.contains(inner) &&
        !before.leaves().any(leaf => leaf.id == item.id)
      })
      .map(item => item.id)
    assert_false(hidden.is_empty())
    let target = before.leaves().last().unwrap().id
    let command = @core.Command::MoveBlockTo(inner, After(target))
    let planned = @core.State::new(before).unwrap().apply(command).snapshot().document
    a.dispatch(command)
    assert_eq(a.view().snapshot.document, planned)
    assert_eq(planned.table_location(inner), None)
    assert_true(
      entries(a.store)
      .filter(item => item.path.contains(inner))
      .all(item => item.path[0] == inner),
    )
    let b = Session::join(client_id=985UL, a.export_update()).unwrap()
    defer b.destroy()
    assert_eq(b.view().snapshot.document, planned)
    a.dispatch(Undo)
    assert_eq(a.view().snapshot.document, before)
    assert_true(
      entries(a.store)
      .filter(item => hidden.contains(item.id))
      .all(item => item.path[0] == outer),
    )
    a.dispatch(Redo)
    assert_eq(a.view().snapshot.document, planned)
    b.receive(a.export_update()).unwrap()
    assert_eq(b.view().snapshot.document, planned)
    let parent = planned.table(outer).unwrap()
    let destination = parent.cell(
      outer,
      parent.rows.last().unwrap(),
      parent.columns[0].id,
    )[0].id()
    a.dispatch(MoveBlockTo(inner, After(destination)))
    assert_eq(
      a.view().snapshot.document.table_location(inner),
      Some((outer, parent.rows.last().unwrap(), parent.columns[0].id)),
    )
    b.receive(a.export_update()).unwrap()
    assert_eq(b.view().snapshot.document, a.view().snapshot.document)
    a.dispatch(Undo)
    assert_eq(a.view().snapshot.document, planned)
  }
}

///|
test "dormant axis markers cannot pin a moved table to its historical parent" {
  let (a, _, inner) = nested_table_fixture()
  defer a.destroy()
  let column = a.view().snapshot.document.table(inner).unwrap().columns[0].id
  a.dispatch(TableAction(inner, DeleteColumn(column)))
  let before = a.view().snapshot.document
  let leaves = before.block_leaves(inner)
  let target = before.leaves().last().unwrap().id
  let planned = @core.State::new(before)
    .unwrap()
    .apply(MoveBlockTo(inner, After(target)))
    .snapshot().document
  // Reproduce previously persisted visible-only moves without rewriting history.
  let operations : Array[@core.Operation] = [
    MoveListSubtree(leaves.map(leaf => leaf.id), target, true),
  ]
  let paths = planned.quote_paths()
  for leaf in leaves {
    operations.push(SetQuotePath(leaf.id, paths[leaf.id]))
  }
  a.store.commit(operations, a.view().snapshot.selection)
  assert_eq(a.store.document(), planned)
  let b = Session::join(client_id=986UL, a.export_update()).unwrap()
  defer b.destroy()
  assert_eq(b.view().snapshot.document, planned)
}

///|
test "table projection gathers active cell fragments under one stable container" {
  let (a, _, inner) = nested_table_fixture()
  defer a.destroy()
  let before = a.view().snapshot.document
  let leaves = before.block_leaves(inner)
  let paths = before.quote_paths()
  let first = leaves[0].id
  let path = paths[first]
  let start = path.search(inner).unwrap()
  // An older move could change one cell prefix while the table stayed nested.
  a.store.commit(
    [SetQuotePath(first, path[start:].to_owned())],
    a.view().snapshot.selection,
  )
  let projected = a.store.document()
  assert_eq(projected.table(inner), before.table(inner))
  assert_eq(projected.table_definitions().length(), 2)
  assert_eq(projected.validate(), None)
}
