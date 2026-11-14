///|
test "whole-table selections follow every current axis rather than stale endpoints" {
  let data : TableData = {
    rows: ["r1", "r2", "r3"],
    columns: [{ id: "c1", width: 160, }, { id: "c2", width: 160, }],
    cells: Map([]),
    header_row: true,
    header_column: false,
    fill_column: None,
    alignment: Center,
    cell_styles: Map([]),
    row_heights: Map([]),
    merges: [],
  }
  let selection : GridSelection = {
    mode: WholeTable,
    anchor_row: "removed",
    anchor_column: "old",
    focus_row: "r1",
    focus_column: "c1",
  }
  assert_eq(data.selection_cells(selection), (data.rows, ["c1", "c2"]))
  assert_eq(
    { ..data, rows: ["new", ..data.rows], }.selection_cells(selection).0,
    ["new", "r1", "r2", "r3"],
  )
}

///|
test "grid coverage classifies row column and whole-table rectangles without changing endpoints" {
  let table : TableData = {
    rows: ["r1", "r2", "r3"],
    columns: [
      { id: "c1", width: 160, },
      { id: "c2", width: 160, },
      { id: "c3", width: 160, },
    ],
    cells: Map([]),
    header_row: true,
    header_column: false,
    fill_column: None,
    alignment: Center,
    cell_styles: Map([]),
    row_heights: Map([]),
    merges: [],
  }
  let rectangle : GridSelection = {
    mode: Cells,
    anchor_row: "r1",
    anchor_column: "c1",
    focus_row: "r2",
    focus_column: "c2",
  }
  assert_eq(table.selection_mode(rectangle), Cells)
  assert_eq(table.selection_mode({ ..rectangle, focus_column: "c3", }), Rows)
  assert_eq(table.selection_mode({ ..rectangle, focus_row: "r3", }), Columns)
  assert_eq(
    table.selection_mode({ ..rectangle, focus_row: "r3", focus_column: "c3", }),
    WholeTable,
  )
  assert_eq(
    table.selection_mode({ ..rectangle, anchor_row: "r3", focus_row: "r1", }),
    Columns,
  )
  assert_eq(
    table.selection_mode({ ..rectangle, mode: Columns, focus_column: "c3", }),
    WholeTable,
  )
  assert_eq(
    table.selection_mode({ ..rectangle, mode: Rows, focus_row: "r3", }),
    WholeTable,
  )
  assert_eq(rectangle.mode, Cells)
  assert_eq(table.selection_mode({ ..rectangle, focus_row: "gone", }), Cells)
}
