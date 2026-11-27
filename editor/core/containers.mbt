///|
/// Content removal must not implicitly remove its editing scope. Structural
/// exits (such as unquoting) deliberately use their own container rules.
fn retain_empty_containers(
  document : Document,
  paragraph : (Array[String]) -> Block,
) -> Document {
  fn walk(blocks : Array[Block], path : Array[String]) -> Array[Block] {
    if blocks.is_empty() {
      return [paragraph(path)]
    }
    blocks.filter_map(block => {
      match block {
        Quote(id, []) if list_content_owner(id) is Some(_) => None
        Quote(id, children) => Some(Quote(id, walk(children, [..path, id])))
        Table(id, data) => {
          let cells = Map([])
          for row in data.rows {
            for column in data.columns {
              if !data.cell_visible(row, column.id) {
                continue
              }
              let cell = table_cell_id(id, row, column.id)
              cells[cell] = walk(
                data.cell(id, row, column.id),
                [..path, id, cell],
              )
            }
          }
          Some(Table(id, { ..data, cells, }))
        }
        _ => Some(block)
      }
    })
  }
  { blocks: walk(document.blocks, []), }
}

///|
pub fn Block::id(self : Block) -> String {
  match self {
    Text(id, _, _) | Quote(id, _) | Table(id, _) => id
  }
}

///|
/// Copy one structural subtree with fresh block, axis and cell identities.
/// Clipboard, duplication and cell filling use the same recursive model.
fn rekey_blocks(
  blocks : Array[Block],
  identity : (String) -> String,
) -> Array[Block] {
  let owners : Map[String, String] = Map([])
  fn rekey(block : Block) -> Block {
    let key = match
      list_content_owner(block.id()).bind(owner => owners.get(owner)) {
      Some(owner) => list_content_id(owner)
      None => identity(block.id())
    }
    match block {
      Text(_, kind, runs) => {
        if kind.is_list() {
          owners[block.id()] = key
        }
        Text(key, kind, runs.map(run => run.without_mention()))
      }
      Quote(_, children) => Quote(key, children.map(rekey))
      Table(old, data) => {
        let rows = data.rows.mapi((i, _) => key + ":r\{i}")
        let columns = data.columns.mapi((i, column) => {
          ..column,
          id: key + ":c\{i}",
        })
        let cells = Map([])
        for r, row in data.rows {
          for c, column in data.columns {
            if data.cell_visible(row, column.id) {
              cells[table_cell_id(key, rows[r], columns[c].id)] = data
                .cell(old, row, column.id)
                .map(rekey)
            }
          }
        }
        Table(key, {
          ..data,
          rows,
          columns,
          cells,
          fill_column: data.fill_column.bind(id => {
            data.columns.search_by(c => c.id == id).map(i => columns[i].id)
          }),
          cell_styles: data.rekey_alignments(old, key, rows, columns),
          row_heights: data.rekey_row_heights(rows),
          merges: data.rekey_merges(rows, columns),
        })
      }
    }
  }
  blocks.map(rekey)
}

///|
pub fn Document::block(self : Document, id : String) -> Block? {
  fn find(blocks : Array[Block]) -> Block? {
    for block in blocks {
      if block.id() == id {
        return Some(block)
      }
      if block is Table(table, data) &&
        find(data.children(table)) is Some(found) {
        return Some(found)
      }
      if block is Quote(_, children) && find(children) is Some(found) {
        return Some(found)
      }
    }
    None
  }
  find(self.blocks)
}

///|
pub fn Document::block_ids(self : Document) -> Array[String] {
  let ids = []
  fn walk(blocks : Array[Block]) {
    for block in blocks {
      ids.push(block.id())
      if block is Table(id, data) {
        walk(data.children(id))
      }
      if block is Quote(_, children) {
        walk(children)
      }
    }
  }
  walk(self.blocks)
  ids
}

///|
pub fn Document::block_leaves(self : Document, id : String) -> Array[Leaf] {
  match self.block(id) {
    Some(Table(id, data)) => {
      let ids = Document::{ blocks: data.children(id), }
        .leaves()
        .map(leaf => leaf.id)
      self.leaves().filter(leaf => ids.contains(leaf.id))
    }
    Some(Quote(_, children)) => {
      let ids = Document::{ blocks: children, }.leaves().map(leaf => leaf.id)
      self.leaves().filter(leaf => ids.contains(leaf.id))
    }
    Some(Text(_, _, _)) =>
      self.leaves().filter(leaf => self.list_subtree(id).contains(leaf.id))
    None => []
  }
}

///|
/// Find a neighboring structural node, keeping containers and list subtrees
/// intact. At a quote boundary, continue among its parent's siblings.
pub fn Document::block_move_target(
  self : Document,
  id : String,
  after : Bool,
) -> String? {
  fn depth(block : Block) -> Int32 {
    match block {
      Text(_, kind, _) => kind.list_depth()
      _ => 0
    }
  }
  fn neighbor(blocks : Array[Block], index : Int32) -> String? {
    let level = depth(blocks[index])
    let step = if after { 1 } else { -1 }
    for i = index + step; i >= 0 && i < blocks.length(); i = i + step {
      let candidate = blocks[i]
      if list_content_owner(candidate.id()) is Some(_) {
        continue
      }
      let candidate_level = depth(candidate)
      if candidate_level < level {
        return None
      }
      if candidate_level == level {
        return Some(candidate.id())
      }
    }
    None
  }
  fn find(blocks : Array[Block]) -> (String?, Bool)? {
    for index, block in blocks {
      if block.id() == id {
        return Some((neighbor(blocks, index), depth(block) == 0))
      }
      if block is Table(table, data) {
        for row in data.rows {
          for column in data.columns {
            if find(data.cell(table, row, column.id)) is Some((target, _)) {
              return Some((target, false))
            }
          }
        }
      }
      if block is Quote(_, children) && find(children) is Some(result) {
        let (target, can_exit) = result
        if target is Some(_) || !can_exit {
          return Some(result)
        }
        return Some((neighbor(blocks, index), true))
      }
    }
    None
  }
  find(self.blocks).bind(result => result.0)
}

///|
fn unwrap_container(state : State, id : String) -> State {
  let before = state.current.document
  fn walk(blocks : Array[Block]) -> Array[Block] {
    let out = []
    for block in blocks {
      match block {
        Quote(key, children) if key == id => out.append(children)
        Quote(key, children) => out.push(Quote(key, walk(children)))
        Table(key, data) => out.push(Table(key, data.map_cells(key, walk)))
        _ => out.push(block)
      }
    }
    out
  }
  let document : Document = { blocks: walk(before.blocks), }
  record(
    state,
    { ..state.current, document, },
    state.next_id,
    path_operations(before, document),
  )
}

///|
/// Block boundaries are editable only within one immediate container. A
/// nested container is a separate scope even when its leaf is adjacent.
fn Document::same_editing_scope(
  self : Document,
  left : String,
  right : String,
) -> Bool {
  let paths = self.quote_paths()
  paths.get(left) == paths.get(right)
}

///|
fn Document::editing_scope(self : Document, id : String) -> Array[Block] {
  fn find(blocks : Array[Block]) -> Array[Block]? {
    if blocks.any(block => block is Text(key, _, _) && key == id) {
      return Some(blocks)
    }
    for block in blocks {
      if block is Table(id, data) {
        for row in data.rows {
          for column in data.columns {
            if find(data.cell(id, row, column.id)) is Some(scope) {
              return Some(scope)
            }
          }
        }
      }
      if block is Quote(_, children) && find(children) is Some(scope) {
        return Some(scope)
      }
    }
    None
  }
  find(self.blocks).unwrap_or([])
}
