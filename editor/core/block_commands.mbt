///|
/// A block removal owns its contents, not the surrounding editing container.
/// If the removal empties that scope, reuse the target as an empty paragraph.
fn delete_block(
  state : State,
  id : String,
  with_descendants~ : Bool = true,
) -> State {
  let doc = state.current.document
  if doc.block(id) is Some(Quote(_, _) | Table(_, _)) {
    return delete_container(state, id)
  }
  let leaves = doc.leaves()
  guard leaves.search_by(leaf => leaf.id == id) is Some(target_index) else {
    return state
  }
  let target = leaves[target_index]
  let owners = if with_descendants { doc.list_subtree(id) } else { [id] }
  let group = Set::from_array(owners)
  let paths = doc.quote_paths()
  let tables : Set[String] = Set([])
  for owner in owners {
    if doc.block(list_content_id(owner)) is Some(content) {
      let attached : Document = { blocks: [content], }
      for leaf in attached.leaves() {
        group.insert(leaf.id)
      }
      for table, _ in attached.table_definitions() {
        tables.insert(table)
      }
    }
  }
  let mut retained = false
  fn walk(blocks : Array[Block]) -> Array[Block] {
    blocks
    .iter()
    .filter_map(block => {
      match block {
        Text(key, _, _) if group.contains(key) => None
        Quote(key, _) if list_content_owner(key) is Some(owner) &&
          group.contains(owner) => None
        Quote(key, children) => Some(Quote(key, walk(children)))
        Table(key, data) => Some(Table(key, data.map_cells(key, walk)))
        _ => Some(block)
      }
    })
    .to_array()
  }
  let document = retain_empty_containers({ blocks: walk(doc.blocks), }, _ => {
    retained = true
    Block::paragraph(id, "")
  })
  let point = if retained {
    Point::{ block: id, offset: 0, }
  } else {
    let path = paths[id]
    let point = if path.is_empty() {
      document.point_at(target.start)
    } else {
      let paths = document.quote_paths()
      let candidates = document
        .leaves()
        .filter(leaf => {
          let candidate = paths[leaf.id]
          candidate.length() >= path.length() &&
          candidate[:path.length()] == path[:]
        })
      match candidates.iter().find_first(leaf => leaf.start >= target.start) {
        Some(next) => Point::{ block: next.id, offset: 0, }
        None =>
          match candidates.last() {
            Some(previous) =>
              Point::{ block: previous.id, offset: previous.text.length(), }
            None =>
              match
                path
                .last()
                .bind(list_content_owner)
                .bind(owner => document.block(owner)) {
                Some(Text(owner, _, runs)) =>
                  Point::{
                    block: owner,
                    offset: runs.map(run => run.text).join("").length(),
                  }
                _ => document.point_at(target.start)
              }
          }
      }
    }
    // Removing the divider can leave a table cell at its old text offset.
    if target.kind == Divider &&
      document.table_location(point.block) is Some(cell) &&
      doc.table_location(id) != Some(cell) &&
      leaves.get(target_index - 1) is Some(previous) &&
      !previous.kind.is_atomic() &&
      doc.same_editing_scope(previous.id, id) {
      Point::{ block: previous.id, offset: previous.text.length(), }
    } else {
      point
    }
  }
  let selection = { anchor: point, focus: point, }
  let operations : Array[Operation] = []
  if retained {
    if !target.runs.is_empty() {
      operations.push(
        ReplaceRange(
          { block: id, offset: 0, },
          { block: id, offset: target.text.length(), },
          "",
          [],
          [],
        ),
      )
    }
    if target.kind != Paragraph {
      operations.push(SetBlockKind(id, Paragraph))
    }
  }
  for table in tables {
    operations.push(EditTable(table, Remove))
  }
  for leaf in leaves {
    if group.contains(leaf.id) && (!retained || leaf.id != id) {
      operations.push(RemoveTextBlock(leaf.id))
    }
  }
  record(state, { document, selection, marks: [], }, state.next_id, operations)
}

///|
/// Preserve rich runs, kind and quote ancestry while assigning a fresh identity.
fn duplicate_block(state : State, id : String) -> State {
  let doc = state.current.document
  if doc.block(id) is Some(Quote(_, _) | Table(_, _)) {
    return duplicate_container(state, id)
  }
  guard doc.leaves().iter().find_first(leaf => leaf.id == id) is Some(leaf) else {
    return state
  }
  let sources = doc.list_item_blocks(id)
  if sources.any(block => list_content_owner(block.id()) is Some(_)) {
    return duplicate_siblings(state, sources)
  }
  let group = doc.list_subtree(id)
  let copies : Map[String, String] = Map([])
  let mut next = state.next_id
  let mut reserved = doc
  for key in group {
    let (copy, counter) = fresh_id(reserved, next, state.prefix)
    copies[key] = copy
    next = counter
    reserved = { blocks: [..reserved.blocks, Block::paragraph(copy, "")], }
  }
  let last = group[group.length() - 1]
  let originals = doc.leaves().filter(item => group.contains(item.id))
  fn walk(blocks : Array[Block]) -> Array[Block] {
    let result = []
    for block in blocks {
      match block {
        Text(key, _, _) if key == last => {
          result.push(block)
          for item in originals {
            result.push(Text(copies[item.id], item.kind, item.runs.copy()))
          }
        }
        Quote(key, children) => result.push(Quote(key, walk(children)))
        Table(key, data) => result.push(Table(key, data.map_cells(key, walk)))
        _ => result.push(block)
      }
    }
    result
  }
  let document : Document = { blocks: walk(doc.blocks), }
  let point = Point::{ block: copies[id], offset: leaf.text.length(), }
  let selection = { anchor: point, focus: point, }
  let operations = group.map(key => DuplicateTextBlock(key, copies[key]))
  if group.length() > 1 {
    operations.push(MoveListSubtree(group.map(key => copies[key]), last, true))
  }
  record(state, { ..state.current, document, selection, }, next, operations)
}

///|
/// Existing sibling moves share the structural destination planner.
fn move_block(
  state : State,
  id : String,
  target : String,
  after : Bool,
) -> State {
  move_block_to(state, id, if after { After(target) } else { Before(target) })
}
