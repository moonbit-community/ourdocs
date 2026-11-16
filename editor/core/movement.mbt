///|
/// Structural destinations refer to real nodes, including container boundaries.
#derive(Eq, Debug)
pub(all) enum BlockDestination {
  Before(String)
  After(String)
  InsideList(String)
}

///|
fn move_block_to(
  state : State,
  id : String,
  destination : BlockDestination,
) -> State {
  let doc = state.current.document
  let (target, after) = match destination {
    Before(id) => (id, false)
    After(id) => (id, true)
    InsideList(id) => (id, true)
  }
  guard id != target &&
    doc.block(id) is Some(source) &&
    doc.block(target) is Some(target_block) else {
    return state
  }
  let source_leaves = doc.block_leaves(id)
  let nesting = destination is InsideList(_)
  let nested_kind = if nesting {
    guard source is Text(_, source_kind, _) &&
      source_kind.supports_inline_formatting() &&
      target_block is Text(_, parent_kind, _) &&
      parent_kind.is_list() else {
      return state
    }
    Some(parent_kind.list_family())
  } else {
    None
  }
  let group = source_leaves.map(leaf => leaf.id)
  if group.contains(target) ||
    Document::{ blocks: [source], }.block(target) is Some(_) {
    return state
  }
  let reference_leaves = doc.block_leaves(target)
  let depth = match target_block {
    Text(_, kind, _) => kind.list_depth() + (if nesting { 1 } else { 0 })
    _ => 0
  }
  let delta = depth - source_leaves[0].kind.list_depth()
  if depth > max_list_depth {
    return state
  }
  if source is Text(_, _, _) &&
    source_leaves.any(leaf => {
      leaf.kind.is_list() && leaf.kind.list_depth() + delta > max_list_depth
    }) {
    return state
  }
  let moved : Array[Block] = []
  fn remove(blocks : Array[Block]) -> Array[Block] {
    let out = []
    for block in blocks {
      if block.id() == id && block is (Quote(_, _) | Table(_, _)) {
        moved.push(block)
      } else {
        match block {
          Text(key, kind, runs) if group.contains(key) =>
            moved.push(
              Text(
                key,
                if key == id && nested_kind is Some(base) && !kind.is_list() {
                  base.with_list_depth(depth)
                } else {
                  kind.with_list_depth(kind.list_depth() + delta)
                },
                runs,
              ),
            )
          Quote(key, children) => out.push(Quote(key, remove(children)))
          Table(key, data) => out.push(Table(key, data.map_cells(key, remove)))
          _ => out.push(block)
        }
      }
    }
    out
  }
  let removed : Document = { blocks: remove(doc.blocks), }
  let mut counter = state.next_id
  let placeholders : Array[Operation] = []
  let rest = retain_empty_containers(removed, path => {
    let (placeholder, next) = fresh_id(doc, counter, state.prefix)
    counter = next
    placeholders.push(InsertTextBlock(group[0], placeholder, Paragraph, false))
    placeholders.push(SetQuotePath(placeholder, path))
    Block::paragraph(placeholder, "")
  })
  let reference = rest.block_leaves(target)
  guard !reference.is_empty() else { return state }
  let anchor = if nesting {
    target
  } else if after {
    reference.last().unwrap().id
  } else {
    reference[0].id
  }
  let insertion_target = if !nesting &&
    after &&
    target_block is Text(_, kind, _) &&
    kind.is_list() {
    reference_leaves.last().unwrap().id
  } else {
    target
  }
  fn insert(blocks : Array[Block]) -> Array[Block] {
    let out = []
    for block in blocks {
      if block.id() == insertion_target {
        if !after {
          out.append(moved)
        }
        out.push(block)
        if after {
          out.append(moved)
        }
      } else {
        match block {
          Quote(key, children) => out.push(Quote(key, insert(children)))
          Table(key, data) => out.push(Table(key, data.map_cells(key, insert)))
          _ => out.push(block)
        }
      }
    }
    out
  }
  let document : Document = { blocks: insert(rest.blocks), }
  if document == doc || document.validate() is Some(_) {
    return state
  }
  let operations : Array[Operation] = [
    ..placeholders,
    if source is (Quote(_, _) | Table(_, _)) {
      let path = document.quote_paths()[group[0]]
      let root = path.search(id).unwrap()
      MoveContainerBlock(id, group, anchor, after, path[:root].to_owned())
    } else if group.length() == 1 {
      MoveTextBlock(group[0], anchor, after)
    } else {
      MoveListSubtree(group, anchor, after)
    },
  ]
  if source is Text(_, _, _) {
    if nested_kind is Some(base) && !source_leaves[0].kind.is_list() {
      operations.push(SetBlockKind(id, base))
      operations.push(SetListDepth(id, depth))
    }
    for leaf in source_leaves {
      if leaf.kind.is_list() && delta != 0 {
        operations.push(SetListDepth(leaf.id, leaf.kind.list_depth() + delta))
      }
    }
  }
  operations.append(path_operations(doc, document))
  record(state, { ..state.current, document, }, counter, operations)
}

///|
pub extend BlockDestination with Eq::{equal, not_equal}

///|
pub extend BlockDestination with @debug.Debug::{to_repr}
