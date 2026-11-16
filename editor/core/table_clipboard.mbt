///|
/// Export a rectangular grid as one standalone table, including rich children.
pub fn TableData::fragment(
  self : TableData,
  table : String,
  selected_rows : Array[String],
  selected_columns : Array[String],
) -> Fragment? {
  let (rows, ids) = self.expand_cells(selected_rows, selected_columns)
  guard !rows.is_empty() && !ids.is_empty() else { return None }
  let columns = self.columns.filter(column => ids.contains(column.id))
  let subset = {
    ..self,
    rows,
    columns,
    header_row: self.header_row && rows[0] == self.rows[0],
    header_column: self.header_column && ids[0] == self.columns[0].id,
    fill_column: self.fill_column.filter(id => ids.contains(id)),
    row_heights: Map::from_array(
      rows
      .iter()
      .filter_map(row => self.row_heights.get(row).map(height => (row, height)))
      .to_array(),
    ),
    merges: self.merges.filter(region => {
      region.rows.any(row => rows.contains(row)) &&
      region.columns.any(column => ids.contains(column))
    }),
  }
  let key = "clip:table"
  let new_rows = rows.mapi((index, _) => "clip:r\{index}")
  let new_columns = columns.mapi((index, column) => {
    ..column,
    id: "clip:c\{index}",
  })
  let mut serial = 0
  fn identity(_ : String) -> String {
    let id = "clip:block:\{serial}"
    serial += 1
    id
  }
  let cells = Map([])
  for r, row in rows {
    for c, column in columns {
      if self.cell_visible(row, column.id) {
        cells[table_cell_id(key, new_rows[r], new_columns[c].id)] = self
          .cell(table, row, column.id)
          .map(block => rekey_block(block, identity))
      }
    }
  }
  let data = {
    ..subset,
    rows: new_rows,
    columns: new_columns,
    cells,
    fill_column: subset.fill_column.bind(id => {
      ids.search(id).map(index => new_columns[index].id)
    }),
    row_heights: subset.rekey_row_heights(new_rows),
    cell_styles: subset.rekey_alignments(table, key, new_rows, new_columns),
    merges: subset.rekey_merges(new_rows, new_columns),
  }
  let fragment = {
    version: 1,
    blocks: [Table(key, data)],
    open_start: false,
    open_end: false,
  }
  if fragment.validate() {
    Some(fragment)
  } else {
    None
  }
}

///|
/// Matching includes merged-cell topology; a paste never silently reshapes cells.
pub fn TableData::accepts_fragment(
  self : TableData,
  rows : Array[String],
  columns : Array[String],
  fragment : Fragment,
) -> Bool {
  guard fragment.validate() && fragment.blocks is [Table(_, source)] else {
    return false
  }
  let (selected_rows, selected_columns) = self.expand_cells(rows, columns)
  guard selected_rows == rows &&
    selected_columns == columns &&
    rows.length() == source.rows.length() &&
    columns.length() == source.columns.length() else {
    return false
  }
  rows
  .mapi((r, row) => {
    columns
    .mapi((c, column) => {
      self.cell_visible(row, column) ==
      source.cell_visible(source.rows[r], source.columns[c].id) &&
      self.cell_span(row, column) ==
      source.cell_span(source.rows[r], source.columns[c].id)
    })
    .all(value => value)
  })
  .all(value => value)
}

///|
fn paste_table_cells(
  state : State,
  table : String,
  rows : Array[String],
  columns : Array[String],
  fragment : Fragment,
) -> State {
  let doc = state.current.document
  guard !state.composing &&
    doc.table(table) is Some(data) &&
    data.accepts_fragment(rows, columns, fragment) &&
    fragment.blocks is [Table(source_id, source)] else {
    return state
  }
  let cells = data.cells.copy()
  let operations : Array[Operation] = []
  let paths = doc.quote_paths()
  let mut counter = state.next_id
  let mut reserved = doc
  for r, row in rows {
    for c, column in columns {
      if !data.cell_visible(row, column) {
        continue
      }
      let old = Document::{ blocks: data.cell(table, row, column), }.leaves()
      let ancestry = paths[old[0].id]
      let prefix = ancestry[:ancestry.search(table).unwrap() + 2].to_owned()
      let content = source.cell(source_id, source.rows[r], source.columns[c].id)
      fn identity(_ : String) -> String {
        let (id, next) = fresh_id(reserved, counter, state.prefix)
        counter = next
        reserved = { blocks: [..reserved.blocks, Block::paragraph(id, "")], }
        id
      }
      let copied : Document = {
        blocks: content.map(block => rekey_block(block, identity)),
      }
      operations.append(table_creation_operations(copied))
      let local_paths = copied.quote_paths()
      let mut reference = old[0].id
      for leaf in copied.leaves() {
        operations.append([
          InsertTextBlock(reference, leaf.id, leaf.kind, true),
          SetQuotePath(leaf.id, [..prefix, ..local_paths[leaf.id]]),
        ])
        if !leaf.kind.is_atomic() && !leaf.text.is_empty() {
          let point = { block: leaf.id, offset: 0, }
          operations.push(ReplaceParts(point, point, [leaf.text], [], []))
          let mut at = 0
          for run in leaf.runs {
            for mark in run.marks {
              operations.push(
                FormatRange(
                  { block: leaf.id, offset: at, },
                  { block: leaf.id, offset: at + run.text.length(), },
                  mark,
                  true,
                ),
              )
            }
            at += run.text.length()
          }
        }
        reference = leaf.id
      }
      for
        nested, _ in Document::{ blocks: data.cell(table, row, column), }.table_definitions() {
        operations.push(EditTable(nested, Remove))
      }
      operations.append(old.map(leaf => RemoveTextBlock(leaf.id)))
      cells[table_cell_id(table, row, column)] = copied.blocks
    }
  }
  let document = map_table(doc, table, _ => { ..data, cells, })
  guard document.validate() is None else { return state }
  let first = Document::{
      blocks: document.table(table).unwrap().cell(table, rows[0], columns[0]),
    }.leaves()[0]
  let point = { block: first.id, offset: 0, }
  record(
    state,
    { document, selection: { anchor: point, focus: point, }, marks: [], },
    counter,
    operations,
  )
}
