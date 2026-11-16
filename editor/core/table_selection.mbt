///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum GridSelectionMode {
  Rows
  Columns
  Cells
  WholeTable
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct GridSelection {
  mode : GridSelectionMode
  anchor_row : String
  anchor_column : String
  focus_row : String
  focus_column : String
}

///|
pub fn TableData::selection_cells(
  self : TableData,
  selection : GridSelection,
) -> (Array[String], Array[String]) {
  fn between(
    ids : Array[String],
    anchor : String,
    focus : String,
  ) -> Array[String] {
    guard ids.search(anchor) is Some(a) && ids.search(focus) is Some(b) else {
      return []
    }
    ids[a.min(b):a.max(b) + 1].to_owned()
  }
  let rows = if selection.mode is Columns || selection.mode is WholeTable {
    self.rows.copy()
  } else {
    between(self.rows, selection.anchor_row, selection.focus_row)
  }
  let ids = self.columns.map(column => column.id)
  let columns = if selection.mode is Rows || selection.mode is WholeTable {
    ids
  } else {
    between(ids, selection.anchor_column, selection.focus_column)
  }
  self.expand_cells(rows, columns)
}

///|
/// Presentation and structural actions follow coverage, independently of gesture.
pub fn TableData::selection_mode(
  self : TableData,
  selection : GridSelection,
) -> GridSelectionMode {
  let (rows, columns) = self.selection_cells(selection)
  if rows.is_empty() || columns.is_empty() {
    return Cells
  }
  if rows.length() == self.rows.length() &&
    columns.length() == self.columns.length() {
    WholeTable
  } else if rows.length() == self.rows.length() {
    Columns
  } else if columns.length() == self.columns.length() {
    Rows
  } else {
    Cells
  }
}

///|
pub extend GridSelectionMode with Eq::{equal, not_equal}

///|
pub extend GridSelectionMode with @debug.Debug::{to_repr}

///|
pub extend GridSelectionMode with ToJson::{to_json}

///|
pub extend GridSelectionMode with FromJson::{from_json}

///|
pub extend GridSelection with Eq::{equal, not_equal}

///|
pub extend GridSelection with @debug.Debug::{to_repr}

///|
pub extend GridSelection with ToJson::{to_json}

///|
pub extend GridSelection with FromJson::{from_json}
