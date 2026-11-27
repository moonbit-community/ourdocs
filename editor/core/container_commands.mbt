///|
fn delete_container(state : State, id : String) -> State {
  let doc = state.current.document
  let group = doc.block_leaves(id)
  if group.is_empty() {
    return state
  }
  fn remove(blocks : Array[Block]) -> Array[Block] {
    blocks
    .iter()
    .filter_map(block => {
      if block.id() == id {
        None
      } else {
        match block {
          Quote(key, children) => Some(Quote(key, remove(children)))
          Table(key, data) => Some(Table(key, data.map_cells(key, remove)))
          _ => Some(block)
        }
      }
    })
    .to_array()
  }
  let first = group[0]
  let mut retained = false
  let mut path = []
  let document = retain_empty_containers({ blocks: remove(doc.blocks), }, scope => {
    retained = true
    path = scope
    Block::paragraph(first.id, "")
  })
  let operations : Array[Operation] = []
  if retained {
    if !first.runs.is_empty() {
      operations.push(
        ReplaceRange(
          { block: first.id, offset: 0, },
          { block: first.id, offset: first.text.length(), },
          "",
          [],
          [],
        ),
      )
    }
    operations.append([
      SetBlockKind(first.id, Paragraph),
      SetQuotePath(first.id, path),
    ])
  }
  for
    table, _ in Document::{ blocks: [doc.block(id).unwrap()], }.table_definitions() {
    operations.push(EditTable(table, Remove))
  }
  for leaf in group {
    if !retained || leaf.id != first.id {
      operations.push(RemoveTextBlock(leaf.id))
    }
  }
  let point = if retained {
    Point::{ block: first.id, offset: 0, }
  } else {
    document.point_at(first.start)
  }
  record(
    state,
    { document, selection: { anchor: point, focus: point, }, marks: [], },
    state.next_id,
    operations,
  )
}

///|
fn duplicate_container(state : State, id : String) -> State {
  let doc = state.current.document
  guard doc.block(id) is Some(source) else { return state }
  duplicate_siblings(state, [source])
}

///|
fn duplicate_siblings(state : State, sources : Array[Block]) -> State {
  let doc = state.current.document
  let id = sources.last().unwrap().id()
  let mut next = state.next_id
  let mut reserved = doc
  let ids : Map[String, String] = Map([])
  fn identity(old : String) -> String {
    let (key, counter) = fresh_id(reserved, next, state.prefix)
    next = counter
    reserved = { blocks: [..reserved.blocks, Block::paragraph(key, "")], }
    ids[old] = key
    key
  }
  let duplicate = rekey_blocks(sources, identity)
  fn insert(blocks : Array[Block]) -> Array[Block] {
    let out = []
    for block in blocks {
      match block {
        _ if block.id() == id => {
          out.push(block)
          out.append(duplicate)
        }
        Quote(key, children) => out.push(Quote(key, insert(children)))
        Table(key, data) => out.push(Table(key, data.map_cells(key, insert)))
        _ => out.push(block)
      }
    }
    out
  }
  let document : Document = { blocks: insert(doc.blocks), }
  let leaves = Document::{ blocks: sources, }.leaves()
  let operations : Array[Operation] = []
  for table, data in document.table_definitions() {
    if doc.table(table) is None {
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
  }
  operations.append(
    leaves.map(leaf => Operation::DuplicateTextBlock(leaf.id, ids[leaf.id])),
  )
  operations.push(
    MoveListSubtree(
      leaves.map(leaf => ids[leaf.id]),
      leaves.last().unwrap().id,
      true,
    ),
  )
  for leaf in leaves {
    operations.push(
      SetQuotePath(ids[leaf.id], document.quote_paths()[ids[leaf.id]]),
    )
  }
  let point : Point = { block: ids[leaves[0].id], offset: 0, }
  record(
    state,
    { document, selection: { anchor: point, focus: point, }, marks: [], },
    next,
    operations,
  )
}
