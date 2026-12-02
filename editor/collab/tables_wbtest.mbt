///|
fn table_fixture() -> Session {
  let session = Session::new(client_id=910UL, initial=@core.Document::empty()).unwrap()
  session.dispatch(InsertTable("b0", true))
  session
}

///|
test "tables insert a full three by three grid and preserve cell editing and history" {
  let a = table_fixture()
  defer a.destroy()
  let doc = a.view().snapshot.document
  let id = doc.blocks[0].id()
  let table = doc.table(id).unwrap()
  assert_eq(table.rows.length(), 3)
  assert_eq(table.columns.length(), 3)
  assert_true(table.header_row)
  assert_false(table.header_column)
  assert_eq(table.fill_column, Some(table.columns[2].id))
  assert_eq(table.alignment, Center)
  assert_eq(a.required_schema(), 8)
  a.dispatch(Insert("Name"))
  a.dispatch(NavigateTable(false))
  a.dispatch(Insert("Notes"))
  a.dispatch(Insert("\nDetails"))
  let edited = a.view().snapshot.document
  assert_eq(
    edited
    .table(id)
    .unwrap()
    .cell(id, table.rows[0], table.columns[1].id)
    .length(),
    2,
  )
  assert_eq(edited.validate(), None)
  a.dispatch(Undo)
  assert_eq(
    a.view().snapshot.document
    .table(id)
    .unwrap()
    .cell(id, table.rows[0], table.columns[1].id)
    .length(),
    1,
  )
  a.dispatch(Redo)
  assert_eq(a.view().snapshot.document, edited)
  let reload = Session::join(client_id=911UL, a.export_update()).unwrap()
  defer reload.destroy()
  assert_eq(reload.view().snapshot.document, edited)
}

///|
test "concurrent row and column additions converge with editable crossing cells" {
  let a = table_fixture()
  let b = Session::join(client_id=912UL, a.export_update()).unwrap()
  defer a.destroy()
  defer b.destroy()
  let id = a.view().snapshot.document.blocks[0].id()
  let table = a.view().snapshot.document.table(id).unwrap()
  a.dispatch(TableAction(id, InsertRow(table.rows[0], "new-row", true)))
  b.dispatch(
    TableAction(
      id,
      InsertColumn(table.columns[0].id, { id: "new-column", width: 140, }, true),
    ),
  )
  exchange(a, b)
  assert_eq(a.view().snapshot.document, b.view().snapshot.document)
  let cell = @core.table_cell_id(id, "new-row", "new-column") + "|p"
  let doc = a.view().snapshot.document
  let at = doc.offset_of({ block: cell, offset: 0, })
  a.dispatch(Select(at, at))
  b.dispatch(Select(at, at))
  a.dispatch(Insert("Alice"))
  b.dispatch(Insert("Bob"))
  exchange(a, b)
  assert_eq(a.view().snapshot.document, b.view().snapshot.document)
  let text = a.view().snapshot.document
    .table(id)
    .unwrap()
    .cell(id, "new-row", "new-column")[0]
  let text = @core.Document::{ blocks: [text], }.plain_text()
  assert_true(text.contains("Alice") && text.contains("Bob"))
  assert_eq(a.view().snapshot.document.validate(), None)
}

///|
test "one shared selection can span two virtual table paragraphs" {
  let a = table_fixture()
  let b = Session::join(client_id=956UL, a.export_update()).unwrap()
  defer a.destroy()
  defer b.destroy()
  let id = a.view().snapshot.document.blocks[0].id()
  let table = a.view().snapshot.document.table(id).unwrap()
  a.dispatch(TableAction(id, InsertRow(table.rows[0], "new-row", true)))
  let reference = table.columns[0].id
  for column in ["first-column", "second-column"] {
    b.dispatch(
      TableAction(
        id,
        InsertColumn(reference, { id: column, width: 140, }, true),
      ),
    )
  }
  exchange(a, b)
  let document = a.view().snapshot.document
  let first = @core.table_cell_id(id, "new-row", "first-column") + "|p"
  let second = @core.table_cell_id(id, "new-row", "second-column") + "|p"
  assert_false(
    entries(a.store).any(item => item.id == first || item.id == second),
  )
  let selection : @core.Selection = {
    anchor: { block: first, offset: 0, },
    focus: { block: second, offset: 0, },
  }
  a.dispatch(
    Select(
      document.offset_of(selection.anchor),
      document.offset_of(selection.focus),
    ),
  )
  assert_eq(a.view().snapshot.selection, selection)
  assert_false(
    entries(a.store).any(item => item.id == first || item.id == second),
  )
  let (anchor, focus) = a.selection_anchors()
  assert_eq(a.resolve_selection(anchor, focus), Some(selection))
  exchange(a, b)
  assert_eq(b.resolve_selection(anchor, focus), Some(selection))
  assert_eq(a.view().snapshot.document, b.view().snapshot.document)
}

///|
test "deleting rows preserves concurrent cell text for structural undo" {
  let a = table_fixture()
  let b = Session::join(client_id=913UL, a.export_update()).unwrap()
  defer a.destroy()
  defer b.destroy()
  let doc = a.view().snapshot.document
  let id = doc.blocks[0].id()
  let table = doc.table(id).unwrap()
  let cell = @core.table_cell_id(id, table.rows[1], table.columns[0].id) + "|p"
  let at = doc.offset_of({ block: cell, offset: 0, })
  b.dispatch(Select(at, at))
  b.dispatch(Insert("Retain peer text"))
  a.dispatch(TableAction(id, DeleteRow(table.rows[1])))
  exchange(a, b)
  assert_eq(a.view().snapshot.document, b.view().snapshot.document)
  assert_eq(a.view().snapshot.document.table(id).unwrap().rows.length(), 2)
  a.dispatch(Undo)
  exchange(a, b)
  assert_eq(a.view().snapshot.document, b.view().snapshot.document)
  assert_true(
    a.view().snapshot.document.plain_text().contains("Retain peer text"),
  )
}

///|
test "clearing columns retains cell scopes and one undo restores all rich paragraphs" {
  let a = table_fixture()
  defer a.destroy()
  let id = a.view().snapshot.document.blocks[0].id()
  let data = a.view().snapshot.document.table(id).unwrap()
  a.dispatch(Insert("First\nSecond"))
  let before = a.view().snapshot.document
  a.dispatch(ClearTableCells(id, data.rows, [data.columns[0].id]))
  let after = a.view().snapshot.document
  assert_eq(after.validate(), None)
  for row in data.rows {
    assert_eq(
      @core.Document::{
        blocks: after.table(id).unwrap().cell(id, row, data.columns[0].id),
      }.plain_text(),
      "",
    )
  }
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, before)
}

///|
test "whole tables move and duplicate without sharing cell identities" {
  let a = table_fixture()
  defer a.destroy()
  let doc = a.view().snapshot.document
  let id = doc.blocks[0].id()
  a.dispatch(Insert("Original"))
  a.dispatch(DuplicateBlock(id))
  let copied = a.view().snapshot.document
  assert_eq(copied.table_definitions().length(), 2)
  assert_eq(copied.validate(), None)
  let copy = copied.blocks[1].id()
  let data = copied.table(copy).unwrap()
  assert_eq(
    @core.Document::{ blocks: data.children(copy), }
    .plain_text()
    .has_prefix("Original"),
    true,
  )
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document.table_definitions().length(), 1)
  a.dispatch(MoveBlockTo(id, After("b0")))
  assert_eq(a.view().snapshot.document.blocks[1].id(), id)
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document.blocks[0].id(), id)
}

///|
test "table and column alignment converge and survive undo reload duplication and bootstrap" {
  let a = table_fixture()
  defer a.destroy()
  let table_id = a.view().snapshot.document.blocks[0].id()
  a.dispatch(TableAction(table_id, SetAlignment(Left)))
  let doc = a.view().snapshot.document
  let id = doc.blocks[0].id()
  let table = doc.table(id).unwrap()
  let b = Session::join(client_id=931UL, a.export_update()).unwrap()
  defer b.destroy()
  a.dispatch(TableAction(id, SetAlignment(Center)))
  b.dispatch(
    TableAction(id, SetCellsAlignment(table.rows, [table.columns[1].id], Right)),
  )
  exchange(a, b)
  let edited = a.view().snapshot.document
  assert_eq(edited, b.view().snapshot.document)
  assert_eq(edited.table(id).unwrap().alignment, Center)
  assert_eq(
    edited
    .table(id)
    .unwrap()
    .cell_alignment(id, table.rows[0], table.columns[1].id),
    Right,
  )
  assert_eq(edited.validate(), None)
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document.table(id).unwrap().alignment, Left)
  assert_eq(
    a.view().snapshot.document
    .table(id)
    .unwrap()
    .cell_alignment(id, table.rows[0], table.columns[1].id),
    Right,
  )
  a.dispatch(Redo)
  assert_eq(a.view().snapshot.document, edited)
  let reloaded = Session::join(client_id=932UL, a.export_update()).unwrap()
  defer reloaded.destroy()
  assert_eq(reloaded.view().snapshot.document, edited)
  let bootstrapped = Session::new(client_id=933UL, initial=edited).unwrap()
  defer bootstrapped.destroy()
  assert_eq(bootstrapped.view().snapshot.document, edited)
  a.dispatch(DuplicateBlock(id))
  let copied = a.view().snapshot.document
  let copy_id = copied.blocks[1].id()
  let copy_table = copied.table(copy_id).unwrap()
  assert_eq(copy_table.alignment, Center)
  assert_eq(
    copy_table.cell_alignment(
      copy_id,
      copy_table.rows[0],
      copy_table.columns[1].id,
    ),
    Right,
  )
  assert_eq(copied.validate(), None)
  a.dispatch(TableAction(copy_id, DeleteColumn(copy_table.columns[1].id)))
  assert_eq(
    a.view().snapshot.document.table(copy_id).unwrap().cell_styles.length(),
    0,
  )
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, copied)
}

///|
test "new centered tables preserve existing table alignment and undo atomically" {
  let a = table_fixture()
  defer a.destroy()
  let first = a.view().snapshot.document.blocks[0].id()
  a.dispatch(TableAction(first, SetAlignment(Left)))
  let before = a.view().snapshot.document
  a.dispatch(InsertTable("b0", true))
  let after = a.view().snapshot.document
  let definitions = after.table_definitions()
  assert_eq(definitions.length(), 2)
  assert_eq(definitions[first].alignment, Left)
  assert_true(
    definitions
    .iter()
    .any(pair => pair.0 != first && pair.1.alignment == Center),
  )
  let restored = Session::join(client_id=955UL, a.export_update()).unwrap()
  defer restored.destroy()
  assert_eq(restored.view().snapshot.document, after)
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, before)
}

///|
test "deleting a large sparse table removes its virtual cells in one undo step" {
  let a = table_fixture()
  defer a.destroy()
  let id = a.view().snapshot.document.blocks[0].id()
  let first = a.view().snapshot.document.table(id).unwrap().rows[0]
  for index in 0..<101 {
    a.dispatch(TableAction(id, InsertRow(first, "extra-row-\{index}", true)))
  }
  a.dispatch(Insert("First cell"))
  let before = a.view().snapshot.document
  assert_eq(before.table(id).unwrap().rows.length(), 104)
  a.dispatch(DeleteBlock(id))
  assert_eq(a.view().snapshot.document.table(id), None)
  assert_eq(a.view().snapshot.document.validate(), None)
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, before)
}

///|
test "whole table deletion retires historical rows and columns and undoes atomically" {
  let a = table_fixture()
  defer a.destroy()
  let id = a.view().snapshot.document.blocks[0].id()
  let data = a.view().snapshot.document.table(id).unwrap()
  a.dispatch(Insert("Keep for undo"))
  a.dispatch(NavigateTable(false))
  a.dispatch(Insert("Hidden column content"))
  a.dispatch(TableAction(id, DeleteColumn(data.columns[1].id)))
  a.dispatch(TableAction(id, DeleteRow(data.rows[0])))
  let before = a.view().snapshot.document
  let b = Session::join(client_id=935UL, a.export_update()).unwrap()
  defer b.destroy()
  a.dispatch(DeleteBlock(id))
  exchange(a, b)
  assert_true(a.view().snapshot.document.table(id) is None)
  assert_eq(a.view().snapshot.document, b.view().snapshot.document)
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, before)
  a.dispatch(Redo)
  assert_true(a.view().snapshot.document.table(id) is None)
}

///|
test "Tab exits the final cell while submit inserts after any row boundary" {
  let a = table_fixture()
  defer a.destroy()
  let doc = a.view().snapshot.document
  let table = doc.blocks[0].id()
  let data = doc.table(table).unwrap()
  let last = @core.table_cell_id(
      table,
      data.rows.last().unwrap(),
      data.columns.last().unwrap().id,
    ) +
    "|p"
  let at = doc.offset_of({ block: last, offset: 0, })
  a.dispatch(Select(at, at))
  a.dispatch(NavigateTable(false))
  assert_eq(a.view().snapshot.selection.focus.block, "b0")
  assert_eq(a.view().snapshot.document.table(table).unwrap().rows.length(), 3)
  let edge = @core.table_cell_id(
      table,
      data.rows[0],
      data.columns.last().unwrap().id,
    ) +
    "|p"
  let at = doc.offset_of({ block: edge, offset: 0, })
  a.dispatch(Select(at, at))
  a.dispatch(SubmitTableCell)
  let added = a.view().snapshot.document.table(table).unwrap()
  assert_eq(added.rows.length(), 4)
  assert_eq(added.rows[0], data.rows[0])
  assert_eq(added.rows[2], data.rows[1])
  assert_eq(
    a.view().snapshot.selection.focus.block,
    @core.table_cell_id(table, added.rows[1], data.columns[0].id) + "|p",
  )
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, doc)
}

///|
test "submitting a cell preserves the table's root position after sync" {
  let a = Session::new(client_id=951UL, initial={
    blocks: [
      @core.Block::paragraph("intro", "Before the table"),
      @core.Block::paragraph("obsolete", "Temporary move target"),
    ],
  }).unwrap()
  defer a.destroy()
  a.dispatch(InsertTable("intro", false))
  let id = a.view().snapshot.document.blocks[0].id()
  a.dispatch(MoveBlockTo("intro", After("obsolete")))
  a.dispatch(MoveBlockTo(id, After("intro")))
  a.dispatch(DeleteBlock("obsolete"))
  let before = a.view().snapshot.document
  assert_eq(before.blocks.map(block => block.id()), ["intro", id])
  let b = Session::join(client_id=952UL, a.export_update()).unwrap()
  defer b.destroy()
  let data = before.table(id).unwrap()
  let edge = @core.table_cell_id(id, data.rows[1], data.columns[2].id) + "|p"
  let at = before.offset_of({ block: edge, offset: 0, })
  a.dispatch(Select(at, at))
  a.dispatch(SubmitTableCell)
  let submitted = a.view().snapshot
  let after = submitted.document
  assert_eq(after.blocks.map(block => block.id()), ["intro", id])
  let rows = after.table(id).unwrap().rows
  assert_eq(rows.length(), 4)
  assert_eq(rows[3], data.rows[2])
  let point : @core.Point = {
    block: @core.table_cell_id(id, rows[2], data.columns[0].id) + "|p",
    offset: 0,
  }
  assert_eq(submitted.selection.focus, point)
  a.selection_anchors() |> ignore
  exchange(a, b)
  assert_eq(a.view().snapshot, submitted)
  let reload = Session::join(client_id=953UL, a.export_update()).unwrap()
  defer reload.destroy()
  assert_eq(reload.view().snapshot.document, after)
  a.dispatch(Undo)
  exchange(a, b)
  assert_eq(a.view().snapshot.document, before)
  a.dispatch(Redo)
  exchange(a, b)
  assert_eq(a.view().snapshot.document, after)
}

///|
test "submitting a cell follows a concurrently moved table" {
  for
    (client_id, peer_id, into_quote) in [
      (954UL, 955UL, false),
      (956UL, 953UL, false),
      (958UL, 959UL, true),
      (960UL, 957UL, true),
    ] {
    let tail = @core.Block::paragraph("tail", "After the table")
    let a = Session::new(client_id~, initial={
      blocks: [
        @core.Block::paragraph("intro", "Before the table"),
        if into_quote {
          @core.Quote("quote", [tail])
        } else {
          tail
        },
      ],
    }).unwrap()
    defer a.destroy()
    a.dispatch(InsertTable("intro", true))
    let before = a.view().snapshot.document
    let id = before.blocks[1].id()
    let b = Session::join(client_id=peer_id, a.export_update()).unwrap()
    defer b.destroy()
    let data = before.table(id).unwrap()
    let edge = @core.table_cell_id(id, data.rows[1], data.columns[2].id) + "|p"
    let at = before.offset_of({ block: edge, offset: 0, })
    a.dispatch(Select(at, at))
    a.dispatch(SubmitTableCell)
    let point = a.view().snapshot.selection.focus
    a.selection_anchors() |> ignore
    a.dispatch(Insert("In the new row"))
    b.dispatch(MoveBlockTo(id, After("tail")))
    exchange(a, b)
    let after = a.view().snapshot.document
    let expected = if into_quote {
      ["intro", "quote"]
    } else {
      ["intro", "tail", id]
    }
    assert_eq(after.blocks.map(block => block.id()), expected)
    let path = after.quote_paths()[point.block]
    assert_eq(path[0], if into_quote { "quote" } else { id })
    assert_eq(after.block_leaves(point.block)[0].text, "In the new row")
  }
}

///|
test "grid formatting applies once to chosen cells and preserves neighboring content" {
  let a = table_fixture()
  defer a.destroy()
  let doc = a.view().snapshot.document
  let id = doc.blocks[0].id()
  let data = doc.table(id).unwrap()
  a.dispatch(Insert("Alpha"))
  a.dispatch(NavigateTable(false))
  a.dispatch(Insert("Beta"))
  let before = a.view().snapshot.document
  let b = Session::join(client_id=937UL, a.export_update()).unwrap()
  defer b.destroy()
  a.dispatch(FormatTableCells(id, data.rows, [data.columns[0].id], Bold, true))
  exchange(a, b)
  let after = a.view().snapshot.document
  assert_eq(after, b.view().snapshot.document)
  assert_true(
    after
    .table(id)
    .unwrap()
    .selected_runs(id, data.rows, [data.columns[0].id])
    .all(run => run.marks.contains(Bold)),
  )
  assert_false(
    after
    .table(id)
    .unwrap()
    .selected_runs(id, data.rows, [data.columns[1].id])
    .any(run => run.marks.contains(Bold)),
  )
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, before)
  a.dispatch(Redo)
  assert_eq(a.view().snapshot.document, after)
}

///|
test "row and column moves preserve identities cell contents alignment and history" {
  let a = table_fixture()
  defer a.destroy()
  let doc = a.view().snapshot.document
  let id = doc.blocks[0].id()
  let data = doc.table(id).unwrap()
  a.dispatch(Insert("Move with the column"))
  let before = a.view().snapshot.document
  let b = Session::join(client_id=938UL, a.export_update()).unwrap()
  defer b.destroy()
  a.dispatch(
    TableAction(id, MoveColumn(data.columns[0].id, data.columns[2].id, true)),
  )
  b.dispatch(TableAction(id, MoveRow(data.rows[0], data.rows[2], true)))
  exchange(a, b)
  let after = a.view().snapshot.document
  assert_eq(after, b.view().snapshot.document)
  let moved = after.table(id).unwrap()
  assert_eq(moved.rows.last().unwrap(), data.rows[0])
  assert_eq(moved.columns.last().unwrap().id, data.columns[0].id)
  assert_eq(
    @core.Document::{
      blocks: moved.cell(id, data.rows[0], data.columns[0].id),
    }.plain_text(),
    "Move with the column",
  )
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document.table(id).unwrap().columns, data.columns)
  assert_eq(a.view().snapshot.document.table(id).unwrap().rows, moved.rows)
  a.dispatch(Redo)
  assert_eq(a.view().snapshot.document, after)
  assert_eq(before.table(id).unwrap().columns, data.columns)
}

///|
test "shared sibling insertion works outside containers and inside table cells" {
  let a = table_fixture()
  defer a.destroy()
  let doc = a.view().snapshot.document
  let id = doc.blocks[0].id()
  for after in [false, true] {
    a.dispatch(
      InsertBlock({ reference: id, kind: Heading(2), after, quoted: false, }),
    )
    let next = a.view().snapshot.document
    let target = a.view().snapshot.selection.focus.block
    assert_eq(next.blocks[if after { 1 } else { 0 }].id(), target)
    assert_true(next.table_location(target) is None)
    a.dispatch(Undo)
    assert_eq(a.view().snapshot.document, doc)
  }
  let data = doc.table(id).unwrap()
  let child = @core.table_cell_id(id, data.rows[0], data.columns[0].id) + "|p"
  a.dispatch(
    InsertBlock({
      reference: child,
      kind: Paragraph,
      after: true,
      quoted: false,
    }),
  )
  let next = a.view().snapshot.document
  assert_eq(
    next.table(id).unwrap().cell(id, data.rows[0], data.columns[0].id).length(),
    2,
  )
  let added = a.view().snapshot.selection.focus.block
  assert_eq(
    next.table_location(added),
    Some((id, data.rows[0], data.columns[0].id)),
  )
  a.dispatch(MoveBlockTo(added, Before(child)))
  assert_eq(
    a.view().snapshot.document
    .table(id)
    .unwrap()
    .cell(id, data.rows[0], data.columns[0].id)[0].id(),
    added,
  )
  assert_eq(a.view().snapshot.document.validate(), None)
}

///|
test "a newly inserted cell supports shared block actions before caret entry" {
  let a = table_fixture()
  defer a.destroy()
  let doc = a.view().snapshot.document
  let id = doc.blocks[0].id()
  let data = doc.table(id).unwrap()
  a.dispatch(TableAction(id, InsertRow(data.rows[0], "fresh-row", true)))
  let before = a.view().snapshot.document
  let cell = @core.table_cell_id(id, "fresh-row", data.columns[2].id) + "|p"
  a.dispatch(
    InsertBlock({
      reference: cell,
      kind: Paragraph,
      after: true,
      quoted: false,
    }),
  )
  let next = a.view().snapshot.document
  assert_eq(
    next.table(id).unwrap().cell(id, "fresh-row", data.columns[2].id).length(),
    2,
  )
  assert_eq(
    next.table_location(a.view().snapshot.selection.focus.block),
    Some((id, "fresh-row", data.columns[2].id)),
  )
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, before)
}

///|
test "table insertion beside a container preserves its parent scope" {
  let a = table_fixture()
  defer a.destroy()
  let initial = a.view().snapshot.document
  let first = initial.blocks[0].id()
  for after in [false, true] {
    a.dispatch(InsertTable(first, after))
    let next = a.view().snapshot.document
    assert_eq(next.table_definitions().length(), 2)
    assert_true(next.blocks[0] is Table(_, _) && next.blocks[1] is Table(_, _))
    assert_eq(next.validate(), None)
    a.dispatch(Undo)
    assert_eq(a.view().snapshot.document, initial)
  }
}

///|
test "deleting a table as the only document block retains a writable paragraph" {
  let a = table_fixture()
  defer a.destroy()
  let original = a.view().snapshot.document
  let table = original.blocks[0]
  let isolated = Session::new(client_id=940UL, initial={ blocks: [table], }).unwrap()
  defer isolated.destroy()
  isolated.dispatch(DeleteBlock(table.id()))
  let after = isolated.view().snapshot.document
  assert_eq(after.table_definitions().length(), 0)
  assert_eq(after.blocks.length(), 1)
  assert_true(after.blocks[0] is Text(_, Paragraph, _))
  isolated.dispatch(Insert("Still writable"))
  assert_eq(isolated.view().snapshot.document.plain_text(), "Still writable")
}

///|
test "cell alignment belongs to identities and row column selections share it" {
  let a = table_fixture()
  defer a.destroy()
  let doc = a.view().snapshot.document
  let id = doc.blocks[0].id()
  let data = doc.table(id).unwrap()
  a.dispatch(
    TableAction(id, SetCellsAlignment(data.rows, [data.columns[1].id], Center)),
  )
  a.dispatch(
    TableAction(
      id,
      SetCellsAlignment([data.rows[1]], data.columns.map(c => c.id), Right),
    ),
  )
  let styled = a.view().snapshot.document
  let table = styled.table(id).unwrap()
  assert_eq(table.cell_alignment(id, data.rows[0], data.columns[1].id), Center)
  assert_eq(table.cell_alignment(id, data.rows[1], data.columns[1].id), Right)
  assert_eq(
    table.selection_alignment(id, data.rows, [data.columns[1].id]),
    None,
  )
  assert_eq(
    table.selection_alignment(id, [data.rows[1]], data.columns.map(c => c.id)),
    Some(Right),
  )
  a.dispatch(TableAction(id, MoveRow(data.rows[1], data.rows[2], true)))
  a.dispatch(
    TableAction(id, MoveColumn(data.columns[1].id, data.columns[2].id, true)),
  )
  let moved = a.view().snapshot.document.table(id).unwrap()
  assert_eq(moved.cell_alignment(id, data.rows[1], data.columns[1].id), Right)
  assert_eq(moved.cell_alignment(id, data.rows[0], data.columns[1].id), Center)
  let restored = Session::join(client_id=941UL, a.export_update()).unwrap()
  defer restored.destroy()
  assert_eq(restored.view().snapshot.document, a.view().snapshot.document)
}

///|
test "cell blocks move between containers and retain a writable source cell" {
  let a = table_fixture()
  defer a.destroy()
  a.dispatch(Insert("Move outside"))
  let before = a.view().snapshot.document
  let id = before.blocks[0].id()
  let data = before.table(id).unwrap()
  let child = @core.table_cell_id(id, data.rows[0], data.columns[0].id) + "|p"
  a.dispatch(MoveBlockTo(child, After(id)))
  let moved = a.view().snapshot.document
  assert_eq(moved.blocks[1].id(), child)
  assert_true(moved.table_location(child) is None)
  assert_eq(
    @core.Document::{
      blocks: moved
      .table(id)
      .unwrap()
      .cell(id, data.rows[0], data.columns[0].id),
    }.plain_text(),
    "",
  )
  assert_eq(moved.validate(), None)
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, before)
  let target = @core.table_cell_id(id, data.rows[1], data.columns[1].id) + "|p"
  a.dispatch(MoveBlockTo(child, After(target)))
  assert_eq(
    a.view().snapshot.document.table_location(child),
    Some((id, data.rows[1], data.columns[1].id)),
  )
  assert_eq(a.view().snapshot.document.validate(), None)
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, before)
}

///|
test "copy paste preserves cell alignment after table identities change" {
  let a = table_fixture()
  defer a.destroy()
  a.dispatch(Insert("Styled"))
  let initial = a.view().snapshot.document
  let id = initial.blocks[0].id()
  let data = initial.table(id).unwrap()
  a.dispatch(
    TableAction(
      id,
      SetCellsAlignment([data.rows[0]], [data.columns[0].id], Right),
    ),
  )
  let doc = a.view().snapshot.document
  let first = doc.block_leaves(id)[0]
  let last = doc.block_leaves(id).last().unwrap()
  a.dispatch(Select(first.start, last.start + last.text.length()))
  let fragment = a.view().snapshot.fragment().unwrap()
  assert_true(fragment.validate())
  assert_true(fragment.blocks[0] is Table(_, _))
  let at = doc.leaves().last().unwrap().start
  a.dispatch(Select(at, at))
  a.dispatch(PasteFragment(fragment))
  let pasted = a.view().snapshot.document
  assert_eq(pasted.validate(), None)
  assert_eq(pasted.table_definitions().length(), 2)
  let copy = pasted
    .table_definitions()
    .iter()
    .find_first(entry => entry.0 != id)
    .unwrap()
  let (copy_id, copy_data) = copy
  assert_eq(
    copy_data.cell_alignment(
      copy_id,
      copy_data.rows[0],
      copy_data.columns[0].id,
    ),
    Right,
  )
}

///|
test "stable grid ranges expand in either direction and grouped axes move atomically" {
  let a = table_fixture()
  defer a.destroy()
  let initial = a.view().snapshot.document
  let id = initial.blocks[0].id()
  let table = initial.table(id).unwrap()
  let selection : @core.GridSelection = {
    mode: Columns,
    anchor_row: table.rows[0],
    focus_row: table.rows[0],
    anchor_column: table.columns[2].id,
    focus_column: table.columns[0].id,
  }
  let (rows, columns) = table.selection_cells(selection)
  assert_eq(rows, table.rows)
  assert_eq(columns, table.columns.map(c => c.id))
  a.dispatch(
    TableAction(id, MoveColumns(columns[:2].to_owned(), columns[2], true)),
  )
  let moved = a.view().snapshot.document
  assert_eq(moved.table(id).unwrap().columns.map(c => c.id), [
    columns[2],
    columns[0],
    columns[1],
  ])
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, initial)
  a.dispatch(TableAction(id, MoveRows(rows[:2].to_owned(), rows[2], true)))
  assert_eq(a.view().snapshot.document.table(id).unwrap().rows, [
    rows[2],
    rows[0],
    rows[1],
  ])
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, initial)
}

///|
test "horizontal and vertical cell styles merge independently and survive duplication" {
  let a = table_fixture()
  defer a.destroy()
  let doc = a.view().snapshot.document
  let id = doc.blocks[0].id()
  let data = doc.table(id).unwrap()
  let b = Session::join(client_id=943UL, a.export_update()).unwrap()
  defer b.destroy()
  a.dispatch(
    TableAction(
      id,
      SetCellsAlignment([data.rows[0]], [data.columns[0].id], Right),
    ),
  )
  b.dispatch(
    TableAction(
      id,
      SetCellsVerticalAlignment([data.rows[0]], [data.columns[0].id], Bottom),
    ),
  )
  exchange(a, b)
  let styled = a.view().snapshot.document
  assert_eq(styled, b.view().snapshot.document)
  assert_eq(
    styled.table(id).unwrap().cell_style(id, data.rows[0], data.columns[0].id),
    { horizontal: Right, vertical: Bottom, },
  )
  a.dispatch(DuplicateBlock(id))
  let copy = a.view().snapshot.document.blocks[1].id()
  let copied = a.view().snapshot.document.table(copy).unwrap()
  assert_eq(copied.cell_style(copy, copied.rows[0], copied.columns[0].id), {
    horizontal: Right,
    vertical: Bottom,
  })
}

///|
test "merge preserves cell blocks and one undo restores original grid while split retains content" {
  let a = table_fixture()
  defer a.destroy()
  let doc = a.view().snapshot.document
  let id = doc.blocks[0].id()
  let data = doc.table(id).unwrap()
  a.dispatch(Insert("Alpha"))
  a.dispatch(NavigateTable(false))
  a.dispatch(Insert("Beta"))
  let before = a.view().snapshot.document
  let b = Session::join(client_id=945UL, a.export_update()).unwrap()
  defer b.destroy()
  let rows = [data.rows[0]]
  let columns = [data.columns[0].id, data.columns[1].id]
  a.dispatch(TableAction(id, MergeCells(rows, columns)))
  exchange(a, b)
  let merged = a.view().snapshot.document
  assert_eq(merged, b.view().snapshot.document)
  assert_eq(merged.validate(), None)
  assert_eq(merged.table(id).unwrap().cell_span(rows[0], columns[0]), (1, 2))
  assert_eq(
    @core.Document::{
      blocks: merged.table(id).unwrap().cell(id, rows[0], columns[0]),
    }.plain_text(),
    "Alpha\nBeta",
  )
  assert_false(merged.table(id).unwrap().cell_visible(rows[0], columns[1]))
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, before)
  a.dispatch(Redo)
  assert_eq(a.view().snapshot.document, merged)
  a.dispatch(TableAction(id, SplitCells(rows, columns)))
  let split = a.view().snapshot.document
  assert_eq(split.table(id).unwrap().merges.length(), 0)
  assert_eq(split.validate(), None)
  assert_eq(
    @core.Document::{
      blocks: split.table(id).unwrap().cell(id, rows[0], columns[0]),
    }.plain_text(),
    "Alpha\nBeta",
  )
  let restored = Session::join(client_id=946UL, a.export_update()).unwrap()
  defer restored.destroy()
  assert_eq(restored.view().snapshot.document, split)
}

///|
test "merged content survives deleting its original anchor axis and undo" {
  for delete_row in [false, true] {
    let a = table_fixture()
    defer a.destroy()
    a.dispatch(Insert("Anchor survives"))
    let doc = a.view().snapshot.document
    let id = doc.blocks[0].id()
    let data = doc.table(id).unwrap()
    a.dispatch(
      TableAction(
        id,
        MergeCells(data.rows[:2].to_owned(), data.columns[:2].map(c => c.id)),
      ),
    )
    let merged = a.view().snapshot.document
    a.dispatch(
      TableAction(
        id,
        if delete_row {
          DeleteRow(data.rows[0])
        } else {
          DeleteColumn(data.columns[0].id)
        },
      ),
    )
    let edited = a.view().snapshot.document
    assert_eq(edited.validate(), None)
    assert_true(edited.plain_text().contains("Anchor survives"))
    let reload = Session::join(client_id=947UL, a.export_update()).unwrap()
    defer reload.destroy()
    assert_eq(reload.view().snapshot.document, edited)
    a.dispatch(Undo)
    assert_eq(a.view().snapshot.document, merged)
  }
}

///|
test "insertion within a merged region expands its span and duplication preserves structure" {
  let a = table_fixture()
  defer a.destroy()
  a.dispatch(Insert("Keep"))
  let doc = a.view().snapshot.document
  let id = doc.blocks[0].id()
  let data = doc.table(id).unwrap()
  a.dispatch(
    TableAction(
      id,
      MergeCells(data.rows[:2].to_owned(), data.columns[:2].map(c => c.id)),
    ),
  )
  a.dispatch(TableAction(id, InsertRow(data.rows[0], "inside-row", true)))
  assert_eq(
    a.view().snapshot.document
    .table(id)
    .unwrap()
    .cell_span(data.rows[0], data.columns[0].id),
    (3, 2),
  )
  a.dispatch(DuplicateBlock(id))
  let next = a.view().snapshot.document
  assert_eq(next.validate(), None)
  assert_eq(next.table_definitions().length(), 2)
  assert_true(next.plain_text().contains("Keep"))
}

///|
test "splitting after deleting the merge anchor retains visible content" {
  let a = table_fixture()
  defer a.destroy()
  a.dispatch(Insert("Retain after anchor deletion"))
  let doc = a.view().snapshot.document
  let id = doc.blocks[0].id()
  let data = doc.table(id).unwrap()
  a.dispatch(
    TableAction(
      id,
      MergeCells(data.rows[:2].to_owned(), data.columns[:2].map(c => c.id)),
    ),
  )
  a.dispatch(TableAction(id, DeleteRow(data.rows[0])))
  a.dispatch(
    TableAction(id, SplitCells([data.rows[1]], data.columns[:2].map(c => c.id))),
  )
  assert_true(
    a.view().snapshot.document
    .plain_text()
    .contains("Retain after anchor deletion"),
  )
  assert_eq(a.view().snapshot.document.validate(), None)
}

///|
test "merging reordered columns follows visible content order" {
  let a = table_fixture()
  defer a.destroy()
  a.dispatch(Insert("Alpha"))
  a.dispatch(NavigateTable(false))
  a.dispatch(Insert("Beta"))
  let initial = a.view().snapshot.document
  let id = initial.blocks[0].id()
  let data = initial.table(id).unwrap()
  a.dispatch(
    TableAction(id, MoveColumn(data.columns[0].id, data.columns[1].id, true)),
  )
  a.dispatch(
    TableAction(id, MergeCells([data.rows[0]], data.columns[:2].map(c => c.id))),
  )
  let merged = a.view().snapshot.document.table(id).unwrap()
  assert_eq(
    @core.Document::{
      blocks: merged.cell(id, data.rows[0], data.columns[1].id),
    }.plain_text(),
    "Beta\nAlpha",
  )
}

///|
test "concurrent typing in an empty merged cell preserves peer content" {
  let a = table_fixture()
  defer a.destroy()
  a.dispatch(Insert("Owner"))
  let doc = a.view().snapshot.document
  let id = doc.blocks[0].id()
  let data = doc.table(id).unwrap()
  let b = Session::join(client_id=948UL, a.export_update()).unwrap()
  defer b.destroy()
  let second = data.cell(id, data.rows[0], data.columns[1].id)[0].id()
  let offset = doc.offset_of({ block: second, offset: 0, })
  b.dispatch(Select(offset, offset))
  b.dispatch(Insert("Peer content"))
  a.dispatch(
    TableAction(id, MergeCells([data.rows[0]], data.columns[:2].map(c => c.id))),
  )
  exchange(a, b)
  let merged = a.view().snapshot.document
  assert_eq(merged, b.view().snapshot.document)
  assert_eq(merged.validate(), None)
  assert_true(merged.plain_text().contains("Owner"))
  assert_true(merged.plain_text().contains("Peer content"))
}

///|
test "overlapping concurrent merges converge to one valid rectangle" {
  let a = table_fixture()
  defer a.destroy()
  a.dispatch(Insert("Retained text"))
  let doc = a.view().snapshot.document
  let id = doc.blocks[0].id()
  let data = doc.table(id).unwrap()
  let b = Session::join(client_id=949UL, a.export_update()).unwrap()
  defer b.destroy()
  a.dispatch(
    TableAction(
      id,
      MergeCells(data.rows[:2].to_owned(), data.columns[:2].map(c => c.id)),
    ),
  )
  b.dispatch(
    TableAction(
      id,
      MergeCells(data.rows[1:].to_owned(), data.columns[1:].map(c => c.id)),
    ),
  )
  exchange(a, b)
  let merged = a.view().snapshot.document
  assert_eq(merged, b.view().snapshot.document)
  assert_eq(merged.validate(), None)
  assert_true(merged.plain_text().contains("Retained text"))
  assert_eq(merged.table(id).unwrap().merges.length(), 1)
}

///|
test "row minimum heights follow stable rows and survive duplication reload and undo" {
  let a = table_fixture()
  defer a.destroy()
  let doc = a.view().snapshot.document
  let id = doc.blocks[0].id()
  let data = doc.table(id).unwrap()
  let row = data.rows[0]
  a.dispatch(TableAction(id, SetRowHeight(row, Some(120))))
  let sized = a.view().snapshot.document
  assert_eq(sized.table(id).unwrap().row_heights.get(row), Some(120))
  a.dispatch(TableAction(id, MoveRow(row, data.rows[2], true)))
  assert_eq(a.view().snapshot.document.table(id).unwrap().row_heights[row], 120)
  a.dispatch(DuplicateBlock(id))
  let copy = a.view().snapshot.document.blocks[1].id()
  let copied = a.view().snapshot.document.table(copy).unwrap()
  assert_eq(copied.row_heights[copied.rows[2]], 120)
  let b = Session::join(client_id=950UL, a.export_update()).unwrap()
  defer b.destroy()
  assert_eq(a.view().snapshot.document, b.view().snapshot.document)
  a.dispatch(TableAction(id, SetRowHeight(row, None)))
  assert_eq(
    a.view().snapshot.document.table(id).unwrap().row_heights.get(row),
    None,
  )
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document.table(id).unwrap().row_heights[row], 120)
  a.dispatch(TableAction(id, DeleteRow(row)))
  assert_eq(
    a.view().snapshot.document.table(id).unwrap().row_heights.get(row),
    None,
  )
  assert_eq(a.view().snapshot.document.validate(), None)
}

///|
test "explicit resizing fixes a fill column and row heights merge with text independently" {
  let a = table_fixture()
  defer a.destroy()
  let doc = a.view().snapshot.document
  let id = doc.blocks[0].id()
  let data = doc.table(id).unwrap()
  let b = Session::join(client_id=951UL, a.export_update()).unwrap()
  defer b.destroy()
  a.dispatch(TableAction(id, ResizeColumn(data.columns[2].id, 240)))
  a.dispatch(TableAction(id, SetRowHeight(data.rows[0], Some(96))))
  b.dispatch(Insert("Content expands naturally"))
  exchange(a, b)
  let next = a.view().snapshot.document
  assert_eq(next, b.view().snapshot.document)
  assert_eq(next.table(id).unwrap().fill_column, None)
  assert_eq(next.table(id).unwrap().row_heights[data.rows[0]], 96)
  assert_true(next.plain_text().contains("Content expands naturally"))
  assert_eq(next.validate(), None)
}

///|
test "filling a rectangle copies rich blocks with independent identities in one undo item" {
  let a = table_fixture()
  defer a.destroy()
  a.dispatch(ToggleMark(Bold))
  a.dispatch(Insert("Copy me"))
  a.dispatch(Insert("\nSecond block"))
  let before = a.view().snapshot.document
  let id = before.blocks[0].id()
  let data = before.table(id).unwrap()
  let b = Session::join(client_id=952UL, a.export_update()).unwrap()
  defer b.destroy()
  a.dispatch(
    FillTableCells(
      id,
      data.rows[0],
      data.columns[0].id,
      data.rows,
      data.columns.map(c => c.id),
    ),
  )
  exchange(a, b)
  let filled = a.view().snapshot.document
  assert_eq(filled, b.view().snapshot.document)
  assert_eq(filled.validate(), None)
  for row in data.rows {
    for column in data.columns {
      let cell = filled.table(id).unwrap().cell(id, row, column.id)
      assert_eq(
        @core.Document::{ blocks: cell, }.plain_text(),
        "Copy me\nSecond block",
      )
      assert_true(
        @core.Document::{ blocks: cell, }.leaves()[0].runs[0].marks.contains(
          Bold,
        ),
      )
    }
  }
  let reload = Session::join(client_id=953UL, a.export_update()).unwrap()
  defer reload.destroy()
  assert_eq(reload.view().snapshot.document, filled)
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, before)
}

///|
test "cell fill copies nested containers while retaining destination cell styles" {
  let a = table_fixture()
  defer a.destroy()
  a.dispatch(
    PasteFragment({
      version: 1,
      blocks: [
        Quote("source-quote", [
          @core.Block::paragraph("source-text", "Quoted content"),
        ]),
      ],
      open_start: false,
      open_end: false,
    }),
  )
  let before = a.view().snapshot.document
  let id = before.blocks[0].id()
  let data = before.table(id).unwrap()
  a.dispatch(
    TableAction(
      id,
      SetCellsAlignment([data.rows[1]], [data.columns[1].id], Right),
    ),
  )
  a.dispatch(
    FillTableCells(
      id,
      data.rows[0],
      data.columns[0].id,
      data.rows[:2].to_owned(),
      data.columns[:2].map(c => c.id),
    ),
  )
  let filled = a.view().snapshot.document
  assert_eq(filled.validate(), None)
  assert_true(
    filled.table(id).unwrap().cell(id, data.rows[1], data.columns[1].id)[0]
    is Quote(_, _),
  )
  assert_eq(
    filled.table(id).unwrap().cell_style(id, data.rows[1], data.columns[1].id).horizontal,
    Right,
  )
  let restored = Session::join(client_id=954UL, a.export_update()).unwrap()
  defer restored.destroy()
  assert_eq(restored.view().snapshot.document, filled)
}

///|
test "grid clipboard exports table layout and pastes independent rich cells atomically" {
  let a = table_fixture()
  defer a.destroy()
  a.dispatch(ToggleMark(Bold))
  a.dispatch(Insert("Alpha"))
  a.dispatch(NavigateTable(false))
  a.dispatch(Insert("Beta"))
  let doc = a.view().snapshot.document
  let id = doc.blocks[0].id()
  let table = doc.table(id).unwrap()
  let fragment = table
    .fragment(id, [table.rows[0]], table.columns[:2].map(c => c.id))
    .unwrap()
  assert_true(fragment.validate())
  assert_true(fragment.html().contains("<table class=\"ace-table\">"))
  assert_eq(fragment.plain_text(), "Alpha\tBeta")
  assert_true(
    table.accepts_fragment(
      [table.rows[1]],
      table.columns[:2].map(c => c.id),
      fragment,
    ),
  )
  a.dispatch(
    PasteTableCells(
      id,
      [table.rows[1]],
      table.columns[:2].map(c => c.id),
      fragment,
    ),
  )
  let pasted = a.view().snapshot.document
  assert_eq(pasted.validate(), None)
  let data = pasted.table(id).unwrap()
  assert_eq(
    @core.Document::{
      blocks: data.cell(id, table.rows[1], table.columns[0].id),
    }.plain_text(),
    "Alpha",
  )
  assert_eq(
    @core.Document::{
      blocks: data.cell(id, table.rows[1], table.columns[1].id),
    }.plain_text(),
    "Beta",
  )
  assert_true(
    @core.Document::{
      blocks: data.cell(id, table.rows[1], table.columns[0].id),
    }.leaves()[0].runs[0].marks.contains(Bold),
  )
  let reload = Session::join(client_id=956UL, a.export_update()).unwrap()
  defer reload.destroy()
  assert_eq(reload.view().snapshot.document, pasted)
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, doc)
  a.dispatch(
    PasteTableCells(id, table.rows, table.columns.map(c => c.id), fragment),
  )
  assert_eq(a.view().snapshot.document, doc)
}

///|
test "copied table slices preserve source widths and fill only when that column is selected" {
  let a = table_fixture()
  defer a.destroy()
  let doc = a.view().snapshot.document
  let id = doc.blocks[0].id()
  let data = doc.table(id).unwrap()
  for include_fill in [false, true] {
    let columns = if include_fill {
      data.columns.map(c => c.id)
    } else {
      data.columns[:2].map(c => c.id)
    }
    let fragment = data.fragment(id, data.rows, columns).unwrap()
    let b = Session::new(client_id=957UL, initial=@core.Document::empty()).unwrap()
    defer b.destroy()
    b.dispatch(PasteFragment(fragment))
    let copied = b.view().snapshot.document
      .table_definitions()
      .values()
      .to_array()[0]
    assert_eq(copied.fill_column is Some(_), include_fill)
    assert_eq(
      copied.columns.map(c => c.width),
      Array::make(columns.length(), 120),
    )
  }
}
