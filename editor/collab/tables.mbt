///|
#derive(ToJson, FromJson)
priv struct TableEvent {
  id : String
  edit : @core.TableEdit
}

///|
/// Table structure is an ordered sequence of stable-ID intentions. Text remains
/// in the document's existing rich-text CRDT and shares its undo transaction.
fn table_definitions(store : Store) -> Map[String, @core.TableData] {
  let result : Map[String, @core.TableData] = Map([])
  for event in store.tables.to_array() {
    guard event is Value(String(raw)) else { continue }
    let decoded : TableEvent? = Some(@json.from_json(@json.parse(raw))) catch {
      _ => None
    }
    guard decoded is Some({ id, edit, }) else { continue }
    if edit is Create(rows, columns) {
      if !result.contains(id) && !rows.is_empty() && !columns.is_empty() {
        result[id] = {
          rows,
          columns,
          cells: Map([]),
          header_row: true,
          header_column: false,
          fill_column: Some(columns.last().unwrap().id),
          alignment: Left,
          cell_styles: Map([]),
          row_heights: Map([]),
          merges: [],
        }
      }
      continue
    }
    guard result.get(id) is Some(data) else { continue }
    if data.rows.is_empty() {
      continue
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
      Create(_, _) => ()
      Remove => rows.clear()
      MergeCells(selected_rows, selected_columns) => {
        let (r, c) = data.expand_cells(selected_rows, selected_columns)
        if data.can_merge(r, c) {
          let keep = merges.filter(region => {
            !region.rows.any(row => r.contains(row)) ||
            !region.columns.any(column => c.contains(column))
          })
          merges.clear()
          merges.append(keep)
          merges.push({ rows: r, columns: c, })
        }
      }
      SplitCells(selected_rows, selected_columns) => {
        let keep = merges.filter(region => {
          !region.rows.any(row => selected_rows.contains(row)) ||
          !region.columns.any(column => selected_columns.contains(column))
        })
        merges.clear()
        merges.append(keep)
      }
      MoveRows(sources, target, after) => {
        let order = data.reordered_axes(sources, target, after, true)
        rows.clear()
        rows.append(order)
      }
      MoveColumns(sources, target, after) => {
        let order = data.reordered_axes(sources, target, after, false)
        let previous = Map::from_array(
          columns.map(column => (column.id, column)),
        )
        columns.clear()
        columns.append(order.map(id => previous[id]))
      }
      MoveRow(source, target, after) => {
        let order = data.reordered_axes([source], target, after, true)
        rows.clear()
        rows.append(order)
      }
      MoveColumn(source, target, after) => {
        let order = data.reordered_axes([source], target, after, false)
        let previous = Map::from_array(
          columns.map(column => (column.id, column)),
        )
        columns.clear()
        columns.append(order.map(id => previous[id]))
      }
      InsertRow(reference, row, after) =>
        if !rows.contains(row) && rows.search(reference) is Some(index) {
          merges = data.insert_merge_axis(reference, row, after, true)
          rows.insert(index + (if after { 1 } else { 0 }), row)
        }
      InsertColumn(reference, column, after) =>
        if !columns.any(c => c.id == column.id) &&
          columns.search_by(c => c.id == reference) is Some(index) {
          merges = data.insert_merge_axis(reference, column.id, after, false)
          columns.insert(index + (if after { 1 } else { 0 }), column)
        }
      DeleteRow(row) =>
        if rows.length() > 1 && rows.search(row) is Some(index) {
          rows.remove(index) |> ignore
          row_heights.remove(row)
          for column in columns {
            cell_styles.remove(@core.table_cell_id(id, row, column.id))
          }
        }
      DeleteColumn(column) =>
        if columns.length() > 1 &&
          columns.search_by(c => c.id == column) is Some(index) {
          columns.remove(index) |> ignore
          if fill_column == Some(column) {
            fill_column = None
          }
          for row in rows {
            cell_styles.remove(@core.table_cell_id(id, row, column))
          }
        }
      ResizeColumn(column, width) =>
        if columns.search_by(c => c.id == column) is Some(index) {
          columns[index] = { ..columns[index], width: width.max(80).min(1600), }
          if fill_column == Some(column) {
            fill_column = None
          }
        }
      SetRowHeight(row, height) =>
        if rows.contains(row) {
          match height {
            Some(value) => row_heights[row] = value.max(45).min(1600)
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
              cell_styles[@core.table_cell_id(id, row, column)] = {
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
              cell_styles[@core.table_cell_id(id, row, column)] = {
                ..data.cell_style(id, row, column),
                vertical: value,
              }
            }
          }
        }
      SetFillColumn(value) =>
        if value is None ||
          (value is Some(column) && columns.any(c => c.id == column)) {
          fill_column = value
        }
    }
    result[id] = {
      rows,
      columns,
      cells: Map([]),
      header_row,
      header_column,
      fill_column,
      alignment,
      cell_styles,
      row_heights,
      merges,
    }
  }
  result
}

///|
fn edit_table(store : Store, id : String, edit : @core.TableEdit) -> Unit {
  if edit is Remove {
    let ranges = []
    for item in entries(store) {
      if item.path.contains(id) {
        for piece in item.pieces {
          ranges.push(
            (
              piece.marker,
              1 + piece.runs.map(run => run.text).join("").length(),
            ),
          )
        }
      }
    }
    ranges.sort_by((a, b) => b.0.compare(a.0))
    for (start, length) in ranges {
      store.text.remove_range(start, length)
    }
  }
  store.tables.push_back(
    Value(String(TableEvent::{ id, edit, }.to_json().stringify())),
  )
  |> ignore
}

///|
/// Empty cross-intersections of concurrent row/column inserts have deterministic
/// identities. Materialization changes no visible document and is idempotent
/// after projection combines concurrent markers for that same identity.
fn ensure_table_paragraph(store : Store, block : String) -> Unit {
  // TableData::cell derives every virtual paragraph ID from its cell ID.
  guard block.has_suffix("|p") else { return }
  let physical = entries(store)
  if physical.any(item => item.id == block) {
    return
  }
  let document = store.document()
  guard document.table_location(block) is Some((table, row, column)) else {
    return
  }
  let path = document.quote_paths()[block]
  let leaves = Set::from_array(
    document.block_leaves(table).map(leaf => leaf.id),
  )
  let reference = ordered_entries(store, physical~)
    .iter()
    .find_first(item => leaves.contains(item.id))
  store.entry_cache = None
  try! store.doc.transact(
    _ => {
      put_marker(store.text, store.text.length(), block, Paragraph, path)
      if reference is Some(item) {
        record_group_move(
          store,
          [block],
          item.id,
          true,
          cell_placement=(table, @core.table_cell_id(table, row, column)),
        )
      }
    },
    origin=b"cell-materialization",
  )
}

///|
/// Deleted axes retain markers for history, but cannot place a live container.
/// Merged regions retain their original anchor cells until content is projected.
fn table_content_keys(id : String, data : @core.TableData) -> Set[String] {
  let keys = Set::from_array(
    data.rows
    .iter()
    .flat_map(row => {
      data.columns.iter().map(column => @core.table_cell_id(id, row, column.id))
    })
    .to_array(),
  )
  for region in data.merges {
    for row in region.rows {
      for column in region.columns {
        keys.insert(@core.table_cell_id(id, row, column))
      }
    }
  }
  keys
}

///|
extend TableEvent with ToJson::{to_json}
