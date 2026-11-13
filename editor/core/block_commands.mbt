///|
/// A block removal owns its contents, not the surrounding editing container.
/// If the removal empties that scope, reuse the target as an empty paragraph.
fn delete_block(state : State, id : String) -> State {
  let doc = state.current.document
  let leaves = doc.leaves()
  guard leaves.iter().find_first(leaf => leaf.id == id) is Some(target) else {
    return state
  }
  let group = doc.list_subtree(id)
  let mut retained = false
  fn walk(blocks : Array[Block]) -> Array[Block] {
    blocks
    .iter()
    .filter_map(block => {
      match block {
        Text(key, _, _) if group.contains(key) => None
        Quote(key, children) => Some(Quote(key, walk(children)))
        _ => Some(block)
      }
    })
    .to_array()
  }
  let document = retain_empty_containers({ blocks: walk(doc.blocks), }, () => {
    retained = true
    Block::paragraph(id, "")
  })
  let point = if retained {
    Point::{ block: id, offset: 0, }
  } else {
    let path = doc.quote_paths()[id]
    if path.is_empty() {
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
        None => {
          let previous = candidates.last().unwrap()
          Point::{ block: previous.id, offset: previous.text.length(), }
        }
      }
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
  for key in group {
    if !retained || key != id {
      operations.push(RemoveTextBlock(key))
    }
  }
  record(state, { document, selection, marks: [], }, state.next_id, operations)
}

///|
/// Preserve rich runs, kind and quote ancestry while assigning a fresh identity.
fn duplicate_block(state : State, id : String) -> State {
  let doc = state.current.document
  guard doc.leaves().iter().find_first(leaf => leaf.id == id) is Some(leaf) else {
    return state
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
/// A text leaf adopts the destination leaf's quote ancestry. Container dragging
/// is deliberately distinct; this command never moves an entire quote subtree.
fn move_block(
  state : State,
  id : String,
  target : String,
  after : Bool,
) -> State {
  if id == target {
    return state
  }
  let doc = state.current.document
  let leaves = doc.leaves()
  guard leaves.any(leaf => leaf.id == id) &&
    leaves.any(leaf => leaf.id == target) else {
    return state
  }
  let group = doc.list_subtree(id)
  if group.contains(target) {
    return state
  }
  let target_group = doc
    .list_subtree(target)
    .filter(key => !group.contains(key))
  let target = if after {
    target_group[target_group.length() - 1]
  } else {
    target
  }
  let source = leaves.iter().find_first(leaf => leaf.id == id).unwrap()
  let destination = leaves
    .iter()
    .find_first(leaf => leaf.id == target_group[0])
    .unwrap()
  let delta = destination.kind.list_depth() - source.kind.list_depth()
  if leaves.any(leaf => {
      group.contains(leaf.id) &&
      leaf.kind.is_list() &&
      leaf.kind.list_depth() + delta > max_list_depth
    }) {
    return state
  }
  let moved : Array[Block] = []
  fn remove(blocks : Array[Block]) -> Array[Block] {
    blocks
    .iter()
    .filter_map(block => {
      match block {
        Text(key, kind, runs) if group.contains(key) => {
          moved.push(
            Text(key, kind.with_list_depth(kind.list_depth() + delta), runs),
          )
          None
        }
        Quote(key, children) => Some(Quote(key, remove(children)))
        _ => Some(block)
      }
    })
    .to_array()
  }
  let rest = remove(doc.blocks)
  if moved.is_empty() {
    return state
  }
  fn insert(blocks : Array[Block]) -> Array[Block] {
    let out = []
    for block in blocks {
      match block {
        Text(key, _, _) if key == target => {
          if !after {
            out.append(moved)
          }
          out.push(block)
          if after {
            out.append(moved)
          }
        }
        Quote(key, children) => out.push(Quote(key, insert(children)))
        _ => out.push(block)
      }
    }
    out
  }
  let mut next_id = state.next_id
  let placeholders : Array[Operation] = []
  let document = retain_empty_containers({ blocks: insert(rest), }, () => {
    let (placeholder, counter) = fresh_id(doc, next_id, state.prefix)
    next_id = counter
    placeholders.push(InsertTextBlock(id, placeholder, Paragraph, false))
    Block::paragraph(placeholder, "")
  })
  if document == doc {
    return state
  }
  let operations : Array[Operation] = [
    ..placeholders,
    if group.length() > 1 {
      MoveListSubtree(group, target, after)
    } else {
      MoveTextBlock(id, target, after)
    },
  ]
  for leaf in leaves {
    if group.contains(leaf.id) && leaf.kind.is_list() && delta != 0 {
      operations.push(SetListDepth(leaf.id, leaf.kind.list_depth() + delta))
    }
  }
  operations.append(path_operations(doc, document))
  record(state, { ..state.current, document, }, next_id, operations)
}
