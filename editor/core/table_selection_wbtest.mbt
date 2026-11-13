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
