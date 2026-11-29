///|
pub let default_table_column_width : Int32 = 120

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct TableColumn {
  id : String
  width : Int32
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum TableAlignment {
  Left
  Center
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum CellAlignment {
  Left
  Center
  Right
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum CellVerticalAlignment {
  Top
  Middle
  Bottom
}

///|
pub fn CellVerticalAlignment::css_value(self : CellVerticalAlignment) -> String {
  match self {
    Top => "top"
    Middle => "middle"
    Bottom => "bottom"
  }
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct CellStyle {
  horizontal : CellAlignment
  vertical : CellVerticalAlignment
}

///|
pub fn CellAlignment::css_value(self : CellAlignment) -> String {
  match self {
    Left => "left"
    Center => "center"
    Right => "right"
  }
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct TableData {
  rows : Array[String]
  columns : Array[TableColumn]
  cells : Map[String, Array[Block]]
  header_row : Bool
  header_column : Bool
  fill_column : String?
  alignment : TableAlignment
  cell_styles : Map[String, CellStyle]
  row_heights : Map[String, Int32]
  merges : Array[TableMerge]
}

///|
/// Structural edits address stable identities, never current row/column indices.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum TableEdit {
  Create(Array[String], Array[TableColumn])
  InsertRow(String, String, Bool)
  InsertColumn(String, TableColumn, Bool)
  DeleteRow(String)
  DeleteColumn(String)
  ResizeColumn(String, Int32)
  SetRowHeight(String, Int32?)
  SetHeaderRow(Bool)
  SetHeaderColumn(Bool)
  SetFillColumn(String?)
  SetAlignment(TableAlignment)
  SetCellsAlignment(Array[String], Array[String], CellAlignment)
  SetCellsVerticalAlignment(Array[String], Array[String], CellVerticalAlignment)
  Remove
  MoveRow(String, String, Bool)
  MoveColumn(String, String, Bool)
  MergeCells(Array[String], Array[String])
  SplitCells(Array[String], Array[String])
  MoveRows(Array[String], String, Bool)
  MoveColumns(Array[String], String, Bool)
}

///|
pub fn table_cell_id(table : String, row : String, column : String) -> String {
  "\{table}|\{row}|\{column}"
}

///|
pub fn TableData::cell_alignment(
  self : TableData,
  table : String,
  row : String,
  column : String,
) -> CellAlignment {
  self.cell_style(table, row, column).horizontal
}

///|
pub fn TableData::cell_style(
  self : TableData,
  table : String,
  row : String,
  column : String,
) -> CellStyle {
  self.cell_styles
  .get(table_cell_id(table, row, column))
  .unwrap_or({ horizontal: Left, vertical: Top, })
}

///|
pub fn TableData::selection_vertical_alignment(
  self : TableData,
  table : String,
  rows : Array[String],
  columns : Array[String],
) -> CellVerticalAlignment? {
  let mut result = None
  for row in rows {
    for column in columns {
      let alignment = self.cell_style(table, row, column).vertical
      if result is Some(previous) && previous != alignment {
        return None
      }
      result = Some(alignment)
    }
  }
  result
}

///|
pub fn TableData::selection_alignment(
  self : TableData,
  table : String,
  rows : Array[String],
  columns : Array[String],
) -> CellAlignment? {
  let mut result = None
  for row in rows {
    for column in columns {
      let alignment = self.cell_alignment(table, row, column)
      if result is Some(previous) && previous != alignment {
        return None
      }
      result = Some(alignment)
    }
  }
  result
}

///|
pub fn TableData::property_edits(
  self : TableData,
  table : String,
) -> Array[TableEdit] {
  let result = []
  for row in self.rows {
    if self.row_heights.get(row) is Some(height) {
      result.push(SetRowHeight(row, Some(height)))
    }
  }
  for row in self.rows {
    for column in self.columns {
      if self.cell_styles.get(table_cell_id(table, row, column.id))
        is Some(style) {
        result.push(SetCellsAlignment([row], [column.id], style.horizontal))
        result.push(
          SetCellsVerticalAlignment([row], [column.id], style.vertical),
        )
      }
    }
  }
  for region in self.merges {
    result.push(MergeCells(region.rows, region.columns))
  }
  result
}

///|
pub fn TableData::rekey_alignments(
  self : TableData,
  old : String,
  target : String,
  rows : Array[String],
  columns : Array[TableColumn],
) -> Map[String, CellStyle] {
  let result = Map([])
  for r, row in self.rows {
    for c, column in self.columns {
      if self.cell_styles.get(table_cell_id(old, row, column.id)) is Some(style) {
        result[table_cell_id(target, rows[r], columns[c].id)] = style
      }
    }
  }
  result
}

///|
/// Row height is a content-respecting minimum keyed by stable row identity.
pub fn TableData::rekey_row_heights(
  self : TableData,
  rows : Array[String],
) -> Map[String, Int32] {
  let result = Map([])
  for index, row in self.rows {
    if self.row_heights.get(row) is Some(height) {
      result[rows[index]] = height
    }
  }
  result
}

///|
pub fn TableData::cell(
  self : TableData,
  table : String,
  row : String,
  column : String,
) -> Array[Block] {
  let id = table_cell_id(table, row, column)
  self.cells.get(id).unwrap_or([Block::paragraph(id + "|p", "")])
}

///|
pub fn TableData::children(self : TableData, table : String) -> Array[Block] {
  let result = []
  for row in self.rows {
    for column in self.columns {
      if self.cell_visible(row, column.id) {
        result.append(self.cell(table, row, column.id))
      }
    }
  }
  result
}

///|
pub fn TableData::map_cells(
  self : TableData,
  table : String,
  f : (Array[Block]) -> Array[Block],
) -> TableData {
  let cells = Map([])
  for row in self.rows {
    for column in self.columns {
      if self.cell_visible(row, column.id) {
        cells[table_cell_id(table, row, column.id)] = f(
          self.cell(table, row, column.id),
        )
      }
    }
  }
  { ..self, cells, }
}

///|
pub fn Document::table(self : Document, id : String) -> TableData? {
  match self.block(id) {
    Some(Table(_, data)) => Some(data)
    _ => None
  }
}

///|
pub fn Document::table_location(
  self : Document,
  block_id : String,
) -> (String, String, String)? {
  fn find(blocks : Array[Block]) -> (String, String, String)? {
    for block in blocks {
      match block {
        Quote(_, children) =>
          if find(children) is Some(found) {
            return Some(found)
          }
        Table(id, data) =>
          for row in data.rows {
            for column in data.columns {
              if !data.cell_visible(row, column.id) {
                continue
              }
              let content = data.cell(id, row, column.id)
              if find(content) is Some(location) {
                return Some(location)
              }
              if Document::{ blocks: content, }.block(block_id) is Some(_) {
                return Some((id, row, column.id))
              }
            }
          }
        _ => ()
      }
    }
    None
  }
  find(self.blocks)
}

///|
pub fn Document::table_definitions(self : Document) -> Map[String, TableData] {
  let result = Map([])
  fn walk(blocks : Array[Block]) {
    for block in blocks {
      match block {
        Table(id, data) => {
          result[id] = data
          walk(data.children(id))
        }
        Quote(_, children) => walk(children)
        _ => ()
      }
    }
  }
  walk(self.blocks)
  result
}

///|
/// Materialize all table metadata in a copied subtree, including nested cells.
fn table_creation_operations(document : Document) -> Array[Operation] {
  let operations = []
  for table, data in document.table_definitions() {
    operations.append([
      EditTable(table, Create(data.rows, data.columns)),
      EditTable(table, SetHeaderRow(data.header_row)),
      EditTable(table, SetHeaderColumn(data.header_column)),
      EditTable(table, SetFillColumn(data.fill_column)),
      EditTable(table, SetAlignment(data.alignment)),
    ])
    for edit in data.property_edits(table) {
      operations.push(EditTable(table, edit))
    }
  }
  operations
}

///|
/// Restore typed table nodes from the shared structural path representation.
pub fn Document::restore_tables(
  self : Document,
  definitions : Map[String, TableData],
) -> Document {
  fn walk(blocks : Array[Block]) -> Array[Block] {
    blocks.map(block => {
      match block {
        Quote(id, children) =>
          match definitions.get(id) {
            Some(data) => {
              let cells : Map[String, Array[Block]] = Map([])
              for child in children {
                if child is Quote(cell, content) {
                  cells[cell] = walk(content)
                }
              }
              Table(id, { ..data, cells, })
            }
            None => Quote(id, walk(children))
          }
        _ => block
      }
    })
  }
  { blocks: walk(self.blocks), }
}

///|
fn map_table(
  document : Document,
  table : String,
  f : (TableData) -> TableData,
) -> Document {
  fn walk(blocks : Array[Block]) -> Array[Block] {
    blocks.map(block => {
      match block {
        Table(id, data) if id == table => Table(id, f(data))
        Table(id, data) => Table(id, data.map_cells(id, walk))
        Quote(id, children) => Quote(id, walk(children))
        _ => block
      }
    })
  }
  { blocks: walk(document.blocks), }
}

///|
fn table_action(state : State, id : String, edit : TableEdit) -> State {
  guard !state.composing && state.current.document.table(id) is Some(data) else {
    return state
  }
  let mut merges = data.merges.copy()
  let rows = data.rows.copy()
  let columns = data.columns.copy()
  let mut header_row = data.header_row
  let mut header_column = data.header_column
  let mut fill_column = data.fill_column
  let mut alignment = data.alignment
  let cell_styles = data.cell_styles.copy()
  let row_heights = data.row_heights.copy()
  match edit {
    Create(_, _) => return state
    Remove => return delete_container(state, id)
    MergeCells(rows, columns) =>
      return merge_table_cells(state, id, rows, columns, false)
    SplitCells(rows, columns) =>
      return merge_table_cells(state, id, rows, columns, true)
    MoveRows(sources, target, after) => {
      let order = data.reordered_axes(sources, target, after, true)
      rows.clear()
      rows.append(order)
    }
    MoveColumns(sources, target, after) => {
      let order = data.reordered_axes(sources, target, after, false)
      let previous = Map::from_array(columns.map(column => (column.id, column)))
      columns.clear()
      columns.append(order.map(id => previous[id]))
    }
    MoveRow(source, target, after) =>
      return table_action(state, id, MoveRows([source], target, after))
    MoveColumn(source, target, after) =>
      return table_action(state, id, MoveColumns([source], target, after))
    InsertRow(reference, row, after) => {
      guard rows.length() < 200 &&
        (rows.length() + 1) * columns.length() <= 4000 &&
        !rows.contains(row) &&
        rows.contains(reference) else {
        return state
      }
      let index = rows.search_by(value => value == reference).unwrap()
      merges = data.insert_merge_axis(reference, row, after, true)
      rows.insert(index + (if after { 1 } else { 0 }), row)
    }
    InsertColumn(reference, column, after) => {
      guard columns.length() < 32 &&
        rows.length() * (columns.length() + 1) <= 4000 &&
        !columns.any(c => c.id == column.id) &&
        columns.any(c => c.id == reference) &&
        column.width >= 80 &&
        column.width <= 1600 else {
        return state
      }
      let index = columns.search_by(value => value.id == reference).unwrap()
      merges = data.insert_merge_axis(reference, column.id, after, false)
      columns.insert(index + (if after { 1 } else { 0 }), column)
    }
    DeleteRow(row) => {
      guard rows.contains(row) else { return state }
      if rows.length() == 1 {
        return delete_container(state, id)
      }
      rows.remove(rows.search_by(value => value == row).unwrap()) |> ignore
      row_heights.remove(row)
      for column in columns {
        cell_styles.remove(table_cell_id(id, row, column.id))
      }
    }
    DeleteColumn(column) => {
      guard columns.any(c => c.id == column) else { return state }
      if columns.length() == 1 {
        return delete_container(state, id)
      }
      columns.remove(columns.search_by(value => value.id == column).unwrap())
      |> ignore
      if fill_column == Some(column) {
        fill_column = None
      }
      for row in rows {
        cell_styles.remove(table_cell_id(id, row, column))
      }
    }
    ResizeColumn(column, width) => {
      guard width >= 80 && width <= 1600 else { return state }
      let index = columns.search_by(value => value.id == column)
      guard index is Some(index) else { return state }
      columns[index] = { ..columns[index], width, }
      if fill_column == Some(column) {
        fill_column = None
      }
    }
    SetRowHeight(row, height) => {
      guard rows.contains(row) else { return state }
      match height {
        Some(value) => {
          guard value >= 45 && value <= 1600 else { return state }
          row_heights[row] = value
        }
        None => row_heights.remove(row)
      }
    }
    SetHeaderRow(value) => header_row = value
    SetHeaderColumn(value) => header_column = value
    SetAlignment(value) => alignment = value
    SetCellsAlignment(selected_rows, selected_columns, value) =>
      for row in selected_rows {
        for column in selected_columns {
          if rows.contains(row) && columns.any(c => c.id == column) {
            cell_styles[table_cell_id(id, row, column)] = {
              ..data.cell_style(id, row, column),
              horizontal: value,
            }
          }
        }
      }
    SetCellsVerticalAlignment(selected_rows, selected_columns, value) =>
      for row in selected_rows {
        for column in selected_columns {
          if rows.contains(row) && columns.any(c => c.id == column) {
            cell_styles[table_cell_id(id, row, column)] = {
              ..data.cell_style(id, row, column),
              vertical: value,
            }
          }
        }
      }
    SetFillColumn(column) => {
      guard column is None ||
        (column is Some(c) && columns.any(value => value.id == c)) else {
        return state
      }
      fill_column = column
    }
  }
  let cells : Map[String, Array[Block]] = Map([])
  for row in rows {
    for column in columns {
      let cell = table_cell_id(id, row, column.id)
      cells[cell] = data.cell(id, row, column.id)
    }
  }
  let next : TableData = {
    rows,
    columns,
    cells,
    header_row,
    header_column,
    fill_column,
    alignment,
    cell_styles,
    row_heights,
    merges,
  }
  let next = { ..next, cells: data.cells.copy(), }.normalize_merged_content(id)
  let next = {
    ..next,
    cells: Map::from_array(
      next.rows
      .iter()
      .flat_map(row => {
        next.columns
        .iter()
        .filter_map(column => {
          if next.cell_visible(row, column.id) {
            Some(
              (table_cell_id(id, row, column.id), next.cell(id, row, column.id)),
            )
          } else {
            None
          }
        })
      })
      .to_array(),
    ),
  }
  if next == data {
    return state
  }
  let document = map_table(state.current.document, id, _ => next)
  let previous = state.current.selection
  let selection = if document.block(previous.focus.block) is Some(_) {
    previous
  } else {
    let leaf = Document::{ blocks: next.children(id), }.leaves()[0]
    let point = { block: leaf.id, offset: 0, }
    { anchor: point, focus: point, }
  }
  record(state, { ..state.current, document, selection, }, state.next_id, [
    EditTable(id, edit),
  ])
}

///|
fn insert_table(state : State, reference : String, after : Bool) -> State {
  let doc = state.current.document
  guard !state.composing && doc.block(reference) is Some(_) else {
    return state
  }
  let (id, counter) = fresh_id(doc, state.next_id, state.prefix)
  let rows = [id + ":r1", id + ":r2", id + ":r3"]
  let columns = [
    TableColumn::{ id: id + ":c1", width: default_table_column_width, },
    { id: id + ":c2", width: default_table_column_width, },
    { id: id + ":c3", width: default_table_column_width, },
  ]
  let cells = Map([])
  for row in rows {
    for column in columns {
      let cell = table_cell_id(id, row, column.id)
      cells[cell] = [Block::paragraph(cell + "|p", "")]
    }
  }
  let data = {
    rows,
    columns,
    cells,
    header_row: true,
    header_column: false,
    fill_column: Some(columns[2].id),
    alignment: Center,
    cell_styles: Map([]),
    row_heights: Map([]),
    merges: [],
  }
  let empty = match doc.block(reference) {
    Some(Text(_, kind, runs)) =>
      !kind.is_atomic() && runs.all(run => run.text.is_empty())
    _ => false
  }
  let after = after && !empty
  fn insert(blocks : Array[Block]) -> Array[Block] {
    let result = []
    for block in blocks {
      if block.id() == reference {
        if !after {
          result.push(Table(id, data))
        }
        result.push(block)
        if after {
          result.push(Table(id, data))
        }
      } else {
        match block {
          Quote(key, children) => result.push(Quote(key, insert(children)))
          Table(key, data) =>
            result.push(Table(key, data.map_cells(key, insert)))
          _ => result.push(block)
        }
      }
    }
    result
  }
  let document : Document = { blocks: insert(doc.blocks), }
  guard document.validate() is None else { return state }
  let source = reference
  let reference = if after {
    doc.block_leaves(reference).last().unwrap().id
  } else {
    doc.block_leaves(reference)[0].id
  }
  let ancestry = doc.quote_paths()[reference]
  let scope = if doc.block(source) is Some(Text(_, _, _)) {
    ancestry
  } else {
    ancestry[:ancestry.search(source).unwrap()].to_owned()
  }
  let ops = [
    EditTable(id, Create(rows, columns)),
    EditTable(id, SetAlignment(Center)),
  ]
  if empty {
    ops.push(SetBlockKind(reference, Paragraph))
  }
  let mut previous = reference
  let mut side = after
  for row in data.rows {
    for column in data.columns {
      let cell = table_cell_id(id, row, column.id)
      let paragraph = cell + "|p"
      ops.push(InsertTextBlock(previous, paragraph, Paragraph, side))
      ops.push(SetQuotePath(paragraph, [..scope, id, cell]))
      previous = paragraph
      side = true
    }
  }
  let point = {
    block: table_cell_id(id, data.rows[0], data.columns[0].id) + "|p",
    offset: 0,
  }
  record(
    state,
    { document, selection: { anchor: point, focus: point, }, marks: [], },
    counter,
    ops,
  )
}

///|
fn navigate_table(
  state : State,
  backwards : Bool,
  backspace~ : Bool = false,
) -> State {
  let doc = state.current.document
  let block = state.current.selection.focus.block
  guard doc.table_location(block) is Some((table, row, column)) &&
    doc.table(table) is Some(data) else {
    return state
  }
  let cells = []
  for r in data.rows {
    for c in data.columns {
      if !data.cell_visible(r, c.id) {
        continue
      }
      cells.push((r, c.id))
    }
  }
  let index = cells.search_by(value => value == (row, column)).unwrap()
  let next = index + (if backwards { -1 } else { 1 })
  if next < 0 {
    guard backspace else { return state }
    let leaves = doc.leaves()
    guard leaves.search_by(leaf => leaf.id == block) is Some(first) && first > 0 else {
      return state
    }
    return navigate_block_boundary(state, leaves[first - 1].id, true)
  }
  if next >= cells.length() {
    let last = doc.block_leaves(table).last().unwrap().id
    let leaves = doc.leaves()
    let index = leaves.search_by(leaf => leaf.id == last).unwrap()
    let added = if leaves.get(index + 1) is Some(_) {
      state
    } else {
      ensure_trailing_paragraph(state)
    }
    let next = added.current.document.leaves().get(index + 1)
    guard next is Some(leaf) else { return state }
    let point = { block: leaf.id, offset: 0, }
    return {
      ..added,
      current: { ..added.current, selection: { anchor: point, focus: point, }, },
    }
  }
  let (r, c) = cells[next]
  let blocks = data.cell(table, r, c)
  let leaves = Document::{ blocks, }.leaves()
  let point = if backspace {
    let leaf = leaves.last().unwrap()
    { block: leaf.id, offset: leaf.text.length(), }
  } else {
    { block: leaves[0].id, offset: 0, }
  }
  {
    ..state,
    current: {
      ..state.current,
      selection: { anchor: point, focus: point, },
      marks: [],
    },
  }
}

///|
fn clear_table_cells(
  state : State,
  id : String,
  rows : Array[String],
  columns : Array[String],
) -> State {
  guard !state.composing && state.current.document.table(id) is Some(data) else {
    return state
  }
  let operations = []
  let mut next = state
  for row in rows {
    for column in columns {
      for block in data.cell(id, row, column) {
        if next.current.document.block(block.id()) is None {
          continue
        }
        next = delete_block(next, block.id())
        operations.append(next.operations)
      }
    }
  }
  { ..next, operations, }
}

///|
pub extend TableColumn with Eq::{equal, not_equal}

///|
pub extend TableColumn with @debug.Debug::{to_repr}

///|
pub extend TableColumn with ToJson::{to_json}

///|
pub extend TableColumn with FromJson::{from_json}

///|
pub extend TableData with Eq::{equal, not_equal}

///|
pub extend TableData with @debug.Debug::{to_repr}

///|
pub extend TableData with ToJson::{to_json}

///|
pub extend TableData with FromJson::{from_json}

///|
pub extend TableEdit with Eq::{equal, not_equal}

///|
pub extend TableEdit with @debug.Debug::{to_repr}

///|
pub extend TableEdit with ToJson::{to_json}

///|
pub extend TableEdit with FromJson::{from_json}

///|
pub extend TableAlignment with Eq::{equal, not_equal}

///|
pub extend TableAlignment with @debug.Debug::{to_repr}

///|
pub extend TableAlignment with ToJson::{to_json}

///|
pub extend TableAlignment with FromJson::{from_json}

///|
pub extend CellAlignment with Eq::{equal, not_equal}

///|
pub extend CellAlignment with @debug.Debug::{to_repr}

///|
pub extend CellAlignment with ToJson::{to_json}

///|
pub extend CellAlignment with FromJson::{from_json}

///|
fn submit_table_cell(state : State) -> State {
  let doc = state.current.document
  guard doc.table_location(state.current.selection.focus.block)
    is Some((table, row, column)) &&
    doc.table(table) is Some(data) else {
    return state
  }
  let top = data
    .cell(table, row, column)
    .any(block => {
      block is Text(id, kind, _) &&
      id == state.current.selection.focus.block &&
      !kind.is_list()
    })
  guard top else { return state }
  let (_, span) = data.cell_span(row, column)
  let column_index = data.columns.search_by(c => c.id == column).unwrap()
  if column_index + span < data.columns.length() {
    return navigate_table(state, false)
  }
  let (id, counter) = fresh_id(doc, state.next_id, state.prefix)
  let (span_rows, _) = if data.merge_region(row, column) is Some(region) {
    data.region_axes(region)
  } else {
    ([row], [column])
  }
  let next = table_action(
    state,
    table,
    InsertRow(span_rows.last().unwrap(), id, true),
  )
  guard !next.operations.is_empty() else { return state }
  let point = {
    block: table_cell_id(table, id, data.columns[0].id) + "|p",
    offset: 0,
  }
  {
    ..next,
    next_id: counter,
    current: { ..next.current, selection: { anchor: point, focus: point, }, },
  }
}

///|
pub fn TableData::selected_runs(
  self : TableData,
  table : String,
  rows : Array[String],
  columns : Array[String],
) -> Array[Run] {
  let result = []
  for row in rows {
    for column in columns {
      if self.rows.contains(row) &&
        self.columns.any(c => c.id == column) &&
        self.cell_visible(row, column) {
        for
          leaf in Document::{ blocks: self.cell(table, row, column), }.leaves() {
          if leaf.kind.supports_inline_formatting() {
            result.append(leaf.runs)
          }
        }
      }
    }
  }
  result
}

///|
fn format_table_cells(
  state : State,
  table : String,
  rows : Array[String],
  columns : Array[String],
  mark : Mark,
  enabled : Bool,
) -> State {
  guard !state.composing && state.current.document.table(table) is Some(data) else {
    return state
  }
  if mark is Link(url) && enabled && !safe_link(url) {
    return state
  }
  let cells = data.cells.copy()
  let operations = []
  for row in rows {
    for column in columns {
      guard data.cell_visible(row, column) &&
        data.rows.contains(row) &&
        data.columns.any(c => c.id == column) else {
        continue
      }
      fn walk(blocks : Array[Block]) -> Array[Block] {
        blocks.map(block => {
          match block {
            Quote(id, children) => Quote(id, walk(children))
            Text(id, kind, runs) if kind.supports_inline_formatting() => {
              let length = runs.map(run => run.text).join("").length()
              if length > 0 {
                operations.push(
                  FormatRange(
                    { block: id, offset: 0, },
                    { block: id, offset: length, },
                    mark,
                    enabled,
                  ),
                )
              }
              Text(
                id,
                kind,
                runs.map(run => {
                  ..run,
                  marks: update_marks(run.marks, mark, !enabled),
                }),
              )
            }
            _ => block
          }
        })
      }
      cells[table_cell_id(table, row, column)] = walk(
        data.cell(table, row, column),
      )
    }
  }
  if operations.is_empty() {
    return state
  }
  let document = map_table(state.current.document, table, _ => {
    ..data,
    cells,
  })
  record(state, { ..state.current, document, }, state.next_id, operations)
}

///|
pub extend CellVerticalAlignment with Eq::{equal, not_equal}

///|
pub extend CellVerticalAlignment with @debug.Debug::{to_repr}

///|
pub extend CellVerticalAlignment with ToJson::{to_json}

///|
pub extend CellVerticalAlignment with FromJson::{from_json}

///|
pub extend CellStyle with Eq::{equal, not_equal}

///|
pub extend CellStyle with @debug.Debug::{to_repr}

///|
pub extend CellStyle with ToJson::{to_json}

///|
pub extend CellStyle with FromJson::{from_json}
