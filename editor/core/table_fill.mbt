///|
/// Copy a frozen source subtree into independent destination cell scopes.
fn fill_table_cells(
  state : State,
  table : String,
  source_row : String,
  source_column : String,
  rows : Array[String],
  columns : Array[String],
) -> State {
  let doc = state.current.document
  guard !state.composing && doc.table(table) is Some(data) else { return state }
  guard data.rows.contains(source_row) &&
    data.columns.any(column => column.id == source_column) &&
    data.cell_span(source_row, source_column) == (1, 1) &&
    rows.all(row => data.rows.contains(row)) &&
    columns.all(column => data.columns.any(value => value.id == column)) &&
    rows.all(row => columns.all(column => data.cell_span(row, column) == (1, 1))) else {
    return state
  }
  let source = data.cell(table, source_row, source_column)
  let source_doc : Document = { blocks: source, }
  let cells = data.cells.copy()
  let paths = doc.quote_paths()
  let operations : Array[Operation] = []
  let mut counter = state.next_id
  let mut reserved = doc
  for row in rows {
    for column in columns {
      if row == source_row && column == source_column {
        continue
      }
      let old = data.cell(table, row, column)
      let old_leaves = Document::{ blocks: old, }.leaves()
      let ancestry = paths[old_leaves[0].id]
      let cell_depth = ancestry.search(table).unwrap() + 2
      let prefix = ancestry[:cell_depth].to_owned()
      let copies : Map[String, String] = Map([])
      fn copy(block : Block) -> Block {
        let (id, next) = fresh_id(reserved, counter, state.prefix)
        counter = next
        reserved = { blocks: [..reserved.blocks, Block::paragraph(id, "")], }
        copies[block.id()] = id
        match block {
          Text(_, kind, runs) => Text(id, kind, runs)
          Quote(_, children) => Quote(id, children.map(copy))
          Table(_, _) => block
        }
      }
      let content = source.map(copy)
      let next_doc : Document = { blocks: content, }
      let local_paths = next_doc.quote_paths()
      let mut reference = old_leaves[0].id
      for leaf in source_doc.leaves() {
        let target = copies[leaf.id]
        operations.append([
          DuplicateTextBlock(leaf.id, target),
          SetQuotePath(target, [..prefix, ..local_paths[target]]),
          MoveTextBlock(target, reference, true),
        ])
        reference = target
      }
      for leaf in old_leaves {
        operations.push(RemoveTextBlock(leaf.id))
      }
      cells[table_cell_id(table, row, column)] = content
    }
  }
  if operations.is_empty() {
    return state
  }
  let document = map_table(doc, table, _ => { ..data, cells, })
  let first = source_doc.leaves()[0]
  let point = { block: first.id, offset: 0, }
  record(
    state,
    { document, selection: { anchor: point, focus: point, }, marks: [], },
    counter,
    operations,
  )
}
