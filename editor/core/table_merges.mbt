///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct TableMerge {
  rows : Array[String]
  columns : Array[String]
}

///|
pub fn TableData::merge_region(
  self : TableData,
  row : String,
  column : String,
) -> TableMerge? {
  self.merges
  .iter()
  .find_first(region => {
    region.rows.contains(row) && region.columns.contains(column)
  })
}

///|
pub fn TableData::region_axes(
  self : TableData,
  region : TableMerge,
) -> (Array[String], Array[String]) {
  (
    self.rows.filter(row => region.rows.contains(row)),
    self.columns
    .filter(column => region.columns.contains(column.id))
    .map(column => column.id),
  )
}

///|
pub fn TableData::cell_owner(
  self : TableData,
  row : String,
  column : String,
) -> (String, String) {
  match self.merge_region(row, column) {
    Some(region) => {
      let (rows, columns) = self.region_axes(region)
      if !rows.is_empty() && !columns.is_empty() {
        (rows[0], columns[0])
      } else {
        (row, column)
      }
    }
    None => (row, column)
  }
}

///|
pub fn TableData::cell_visible(
  self : TableData,
  row : String,
  column : String,
) -> Bool {
  self.cell_owner(row, column) == (row, column)
}

///|
pub fn TableData::cell_span(
  self : TableData,
  row : String,
  column : String,
) -> (Int32, Int32) {
  match self.merge_region(row, column) {
    Some(region) => {
      let (rows, columns) = self.region_axes(region)
      (rows.length(), columns.length())
    }
    None => (1, 1)
  }
}

///|
pub fn TableData::expand_cells(
  self : TableData,
  rows : Array[String],
  columns : Array[String],
) -> (Array[String], Array[String]) {
  let selected_rows = Set::from_array(rows)
  let selected_columns = Set::from_array(columns)
  let mut changed = true
  while changed {
    changed = false
    for region in self.merges {
      let (region_rows, region_columns) = self.region_axes(region)
      if region_rows.any(row => selected_rows.contains(row)) &&
        region_columns.any(column => selected_columns.contains(column)) {
        for row in region_rows {
          if !selected_rows.contains(row) {
            selected_rows.insert(row)
            changed = true
          }
        }
        for column in region_columns {
          if !selected_columns.contains(column) {
            selected_columns.insert(column)
            changed = true
          }
        }
      }
    }
  }
  let row_indices = self.rows
    .mapi((index, row) => (index, row))
    .filter(pair => selected_rows.contains(pair.1))
    .map(pair => pair.0)
  let column_ids = self.columns.map(column => column.id)
  let column_indices = column_ids
    .mapi((index, column) => (index, column))
    .filter(pair => selected_columns.contains(pair.1))
    .map(pair => pair.0)
  if row_indices.is_empty() || column_indices.is_empty() {
    return ([], [])
  }
  (
    self.rows[row_indices[0]:row_indices.last().unwrap() + 1].to_owned(),
    column_ids[column_indices[0]:column_indices.last().unwrap() + 1].to_owned(),
  )
}

///|
pub fn TableData::can_merge(
  self : TableData,
  rows : Array[String],
  columns : Array[String],
) -> Bool {
  let (rows, columns) = self.expand_cells(rows, columns)
  rows.length() * columns.length() > 1 &&
  rows.any(row => columns.any(column => self.cell_visible(row, column))) &&
  !self.merges.any(region => {
    let (r, c) = self.region_axes(region)
    r == rows && c == columns
  })
}

///|
pub fn TableData::rekey_merges(
  self : TableData,
  rows : Array[String],
  columns : Array[TableColumn],
) -> Array[TableMerge] {
  self.merges
  .map(region => {
    rows: region.rows
    .iter()
    .filter_map(row => self.rows.search(row).map(index => rows[index]))
    .to_array(),
    columns: region.columns
    .iter()
    .filter_map(column => {
      self.columns
      .search_by(c => c.id == column)
      .map(index => columns[index].id)
    })
    .to_array(),
  })
  .filter(region => !region.rows.is_empty() && !region.columns.is_empty())
}

///|
fn merge_table_cells(
  state : State,
  table : String,
  selected_rows : Array[String],
  selected_columns : Array[String],
  split : Bool,
) -> State {
  let doc = state.current.document
  guard doc.table(table) is Some(data) else { return state }
  let (rows, columns) = data.expand_cells(selected_rows, selected_columns)
  if rows.is_empty() || columns.is_empty() {
    return state
  }
  if !split && !data.can_merge(rows, columns) {
    return state
  }
  let affected = data.merges.filter(region => {
    region.rows.any(row => rows.contains(row)) &&
    region.columns.any(column => columns.contains(column))
  })
  if split && affected.is_empty() {
    return state
  }
  let merges = data.merges.filter(region => !affected.contains(region))
  let cells = data.cells.copy()
  let inserted = []
  let mut counter = state.next_id
  let mut reserved = doc
  if split {
    let paths = doc.quote_paths()
    for region in affected {
      let (region_rows, region_columns) = data.region_axes(region)
      let owner = data.cell(table, region_rows[0], region_columns[0])
      let reference = Document::{ blocks: owner, }.leaves().last().unwrap().id
      let ancestry = paths[reference]
      let depth = ancestry.search(table).unwrap()
      for row in region_rows {
        for column in region_columns {
          if row != region_rows[0] || column != region_columns[0] {
            let (id, next) = fresh_id(reserved, counter, state.prefix)
            counter = next
            reserved = {
              blocks: [..reserved.blocks, Block::paragraph(id, "")],
            }
            cells[table_cell_id(table, row, column)] = [
              Block::paragraph(id, ""),
            ]
            inserted.push(InsertTextBlock(reference, id, Paragraph, true))
            inserted.push(
              SetQuotePath(
                id,
                [
                  ..ancestry[:depth + 1].to_owned(),
                  table_cell_id(table, row, column),
                ],
              ),
            )
          }
        }
      }
    }
  }
  if !split {
    let content = []
    for row in rows {
      for column in columns {
        if data.cell_visible(row, column) {
          content.append(data.cell(table, row, column))
        }
      }
    }
    let populated = content.filter(block => {
      match block {
        Text(_, Paragraph, runs) => runs.any(run => !run.text.is_empty())
        _ => true
      }
    })
    let content = if populated.is_empty() { [content[0]] } else { populated }
    cells[table_cell_id(table, rows[0], columns[0])] = content
    for row in rows {
      for column in columns {
        if row != rows[0] || column != columns[0] {
          cells.remove(table_cell_id(table, row, column))
        }
      }
    }
    merges.push({ rows, columns, })
  }
  let document = map_table(doc, table, _ => { ..data, cells, merges, })
  let operations = [..inserted, ..path_operations(doc, document)]
  let canonical = document.quote_paths()
  for leaf in document.block_leaves(table) {
    operations.push(SetQuotePath(leaf.id, canonical[leaf.id]))
  }
  if !split {
    let desired = Document::{
        blocks: document.table(table).unwrap().cell(table, rows[0], columns[0]),
      }
      .leaves()
      .map(leaf => leaf.id)
    for index in 1..<desired.length() {
      operations.push(MoveTextBlock(desired[index], desired[index - 1], true))
    }
    let keep = Set::from_array(document.leaves().map(leaf => leaf.id))
    for leaf in doc.leaves() {
      if !keep.contains(leaf.id) {
        operations.push(RemoveTextBlock(leaf.id))
      }
    }
  }
  operations.push(
    EditTable(
      table,
      if split {
        SplitCells(rows, columns)
      } else {
        MergeCells(rows, columns)
      },
    ),
  )
  let first = Document::{
      blocks: document.table(table).unwrap().cell(table, rows[0], columns[0]),
    }.leaves()[0]
  let selection = if document.block(state.current.selection.focus.block)
    is Some(_) {
    state.current.selection
  } else {
    {
      anchor: { block: first.id, offset: 0, },
      focus: { block: first.id, offset: 0, },
    }
  }
  record(state, { ..state.current, document, selection, }, counter, operations)
}

///|
pub extend TableMerge with Eq::{equal, not_equal}

///|
pub extend TableMerge with @debug.Debug::{to_repr}

///|
pub extend TableMerge with ToJson::{to_json}

///|
pub extend TableMerge with FromJson::{from_json}

///|
/// Structural projection preserves merged content even after its original anchor
/// row or column is deleted. The raw cell path remains a stable history key.
pub fn TableData::normalize_merged_content(
  self : TableData,
  table : String,
) -> TableData {
  let cells = self.cells.copy()
  let merges = []
  for region in self.merges {
    let (rows, columns) = self.region_axes(region)
    if rows.is_empty() || columns.is_empty() {
      continue
    }
    let owner = table_cell_id(table, rows[0], columns[0])
    let content = []
    let seen = Set([])
    for row in region.rows {
      for column in region.columns {
        if self.cells.get(table_cell_id(table, row, column)) is Some(blocks) {
          for block in blocks {
            if !seen.contains(block.id()) {
              seen.insert(block.id())
              content.push(block)
            }
          }
        }
      }
    }
    if !content.is_empty() {
      cells[owner] = content
    }
    for row in region.rows {
      for column in region.columns {
        let key = table_cell_id(table, row, column)
        if key != owner {
          cells.remove(key)
        }
      }
    }
    merges.push(region)
  }
  { ..self, cells, merges, }
}

///|
pub fn TableData::expand_axis(
  self : TableData,
  sources : Array[String],
  row_axis : Bool,
) -> Array[String] {
  let selected = Set::from_array(sources)
  let mut changed = true
  while changed {
    changed = false
    for region in self.merges {
      let ids = if row_axis { region.rows } else { region.columns }
      if ids.any(id => selected.contains(id)) {
        for id in ids {
          if !selected.contains(id) {
            selected.insert(id)
            changed = true
          }
        }
      }
    }
  }
  if row_axis {
    self.rows.filter(id => selected.contains(id))
  } else {
    self.columns
    .filter(column => selected.contains(column.id))
    .map(column => column.id)
  }
}

///|
pub fn TableData::insert_merge_axis(
  self : TableData,
  reference : String,
  added : String,
  after : Bool,
  row_axis : Bool,
) -> Array[TableMerge] {
  let axes = if row_axis {
    self.rows
  } else {
    self.columns.map(column => column.id)
  }
  guard axes.search(reference) is Some(index) else { return self.merges.copy() }
  let neighbor = axes.get(index + (if after { 1 } else { -1 }))
  self.merges.map(region => {
    let ids = if row_axis { region.rows } else { region.columns }
    if ids.contains(reference) && neighbor is Some(next) && ids.contains(next) {
      if row_axis {
        { ..region, rows: [..region.rows, added], }
      } else {
        { ..region, columns: [..region.columns, added], }
      }
    } else {
      region
    }
  })
}

///|
/// Reordering treats every intersected merge as one structural axis group.
pub fn TableData::reordered_axes(
  self : TableData,
  sources : Array[String],
  target : String,
  after : Bool,
  row_axis : Bool,
) -> Array[String] {
  let axes = if row_axis {
    self.rows.copy()
  } else {
    self.columns.map(column => column.id)
  }
  let moved = self.expand_axis(sources, row_axis)
  let targets = self.expand_axis([target], row_axis)
  if moved.is_empty() ||
    targets.is_empty() ||
    targets.any(id => moved.contains(id)) {
    return axes
  }
  let target = if after { targets.last().unwrap() } else { targets[0] }
  let remaining = axes.filter(id => !moved.contains(id))
  let index = remaining.search(target).unwrap() + (if after { 1 } else { 0 })
  [..remaining[:index].to_owned(), ..moved, ..remaining[index:].to_owned()]
}
