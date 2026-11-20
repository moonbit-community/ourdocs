///|
/// A single block-boundary policy serves all input paths and atomic block kinds.
/// Headings step down first. Plain empty paragraphs are removed
/// before selecting the preceding atom; nonempty paragraphs stay untouched.
fn backspace_boundary(state : State) -> State? {
  let snapshot = state.current
  guard snapshot.selection.anchor == snapshot.selection.focus else {
    return None
  }
  let leaves = snapshot.document.leaves()
  guard leaves
    .iter()
    .find_first(leaf => leaf.id == snapshot.selection.focus.block)
    is Some(leaf) else {
    return None
  }
  let offset = snapshot.selection.focus.offset
  if offset == 0 {
    if leaf.kind is CodeBlock(_) {
      return Some(
        if leaf.text.is_empty() {
          { ..state, selected_empty_code: Some(leaf.id), }
        } else {
          state
        },
      )
    }
    let document = snapshot.document
    if document.table_location(leaf.id) is Some((table, row, column)) &&
      document.table(table) is Some(data) {
      let cell = Document::{ blocks: data.cell(table, row, column), }.leaves()
      if cell[0].id == leaf.id {
        if cell.length() == 1 && leaf.kind == Paragraph && leaf.text.is_empty() {
          return Some(navigate_table(state, true, backspace=true))
        }
        return Some(state)
      }
    }
    if leaf.kind is Heading(_) {
      return Some(state.apply(SetKind(Paragraph)))
    }
    if leaf.kind.is_list() {
      return Some(indent_list(state, true))
    }
    let scope = snapshot.document.editing_scope(leaf.id)
    if leaf.kind == Paragraph &&
      scope.get(0) is Some(Text(first, _, _)) &&
      first == leaf.id &&
      !snapshot.document.quote_paths()[leaf.id].is_empty() {
      return Some(exit_quote_block(state, leaf.id))
    }
    let index = leaves.filter(item => item.start < leaf.start).length()
    if index == 0 {
      return Some(state)
    }
    let previous = leaves[index - 1]
    if !snapshot.document.same_editing_scope(leaf.id, previous.id) {
      let next = if leaf.kind == Paragraph && leaf.text.is_empty() {
        delete_block(state, leaf.id)
      } else {
        state
      }
      return Some(navigate_block_boundary(next, previous.id, true))
    }
    if leaf.kind == Paragraph &&
      leaf.text.is_empty() &&
      !leaves[index - 1].kind.is_atomic() {
      return Some(
        navigate_block_boundary(delete_block(state, leaf.id), previous.id, true),
      )
    }
    if index > 0 && leaves[index - 1].kind.is_atomic() {
      let atom = leaves[index - 1]
      let next = if leaf.kind == Paragraph && leaf.text.is_empty() {
        delete_block(state, leaf.id)
      } else {
        state
      }
      return Some({
        ..next,
        current: select(
          next.current,
          atom.start,
          atom.start + atom.text.length(),
        ),
      })
    }
  }
  if leaf.kind.is_atomic() && offset == leaf.text.length() {
    return Some({
      ..state,
      current: select(snapshot, leaf.start, leaf.start + leaf.text.length()),
    })
  }
  None
}

///|
fn forward_delete_boundary(state : State) -> State? {
  let snapshot = state.current
  if snapshot.selection.anchor != snapshot.selection.focus {
    return None
  }
  let leaves = snapshot.document.leaves()
  guard leaves
    .iter()
    .find_first(leaf => leaf.id == snapshot.selection.focus.block)
    is Some(active) else {
    return None
  }
  if snapshot.selection.focus.offset != active.text.length() {
    return None
  }
  if snapshot.document.table_location(active.id) is Some(location) {
    let next = leaves.iter().find_first(leaf => leaf.start > active.start)
    if next is None ||
      (
        next is Some(next) &&
        snapshot.document.table_location(next.id) != Some(location)
      ) {
      return Some(state)
    }
  }
  let next = leaves.iter().find_first(leaf => leaf.start > active.start)
  if next is Some(next) &&
    !snapshot.document.same_editing_scope(active.id, next.id) {
    return Some(navigate_block_boundary(state, next.id, false))
  }
  None
}

///|
/// Crossing structural boundaries navigates into the adjacent leaf without
/// merging scopes. Stable identities survive deletion; old offsets do not.
fn navigate_block_boundary(
  state : State,
  id : String,
  backwards : Bool,
) -> State {
  let doc = state.current.document
  guard doc.leaves().iter().find_first(leaf => leaf.id == id) is Some(leaf) else {
    return state
  }
  let (anchor, focus) = if leaf.kind.is_atomic() {
    (leaf.start, leaf.start + 1)
  } else {
    let at = leaf.start + (if backwards { leaf.text.length() } else { 0 })
    (at, at)
  }
  { ..state, current: select(state.current, anchor, focus), }
}

///|
/// Lift only this leaf from its innermost quote, preserving quoted neighbors.
fn exit_quote_block(state : State, block : String) -> State {
  let doc = state.current.document
  guard doc.quote_paths()[block].last() is Some(quote) else { return state }
  let (suffix, next_id) = fresh_id(doc, state.next_id, state.prefix)
  fn walk(blocks : Array[Block]) -> Array[Block] {
    let out = []
    for item in blocks {
      match item {
        Quote(id, children) if id == quote => {
          let mut before = true
          let left = []
          let right = []
          let lifted = []
          for child in children {
            if child is Text(id, _, _) && id == block {
              before = false
              lifted.push(child)
            } else if before {
              left.push(child)
            } else {
              right.push(child)
            }
          }
          if !left.is_empty() {
            out.push(Quote(id, left))
          }
          out.append(lifted)
          if !right.is_empty() {
            out.push(Quote(if left.is_empty() { id } else { suffix }, right))
          }
        }
        Quote(id, children) => out.push(Quote(id, walk(children)))
        Table(id, data) => out.push(Table(id, data.map_cells(id, walk)))
        _ => out.push(item)
      }
    }
    out
  }
  let document : Document = { blocks: walk(doc.blocks), }
  record(
    state,
    { ..state.current, document, },
    next_id,
    path_operations(doc, document),
  )
}
