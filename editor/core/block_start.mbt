///|
/// A single block-boundary policy serves all input paths and atomic block kinds.
/// For headings and code blocks, remove a preceding empty sibling first.
/// Empty paragraphs after an atom are removed before selecting that atom.
fn backspace_boundary(state : State, preview? : String) -> State? {
  let snapshot = state.current
  guard snapshot.selection.anchor == snapshot.selection.focus else {
    return None
  }
  let document = snapshot.document
  let leaves = document.leaves()
  guard leaves.search_by(leaf => leaf.id == snapshot.selection.focus.block)
    is Some(index) else {
    return None
  }
  let leaf = leaves[index]
  let offset = snapshot.selection.focus.offset
  fn whole_block(item : Leaf) -> Bool {
    item.kind.is_atomic() || preview == Some(item.id)
  }
  if offset == 0 {
    let paths = document.quote_paths()
    let path = paths[leaf.id]
    if path.last().bind(list_content_owner) is Some(owner) &&
      document.editing_scope(leaf.id).get(0) is Some(Text(first, _, _)) &&
      first == leaf.id {
      return Some(
        if leaf.text.is_empty() {
          delete_block(state, leaf.id)
        } else {
          navigate_block_boundary(state, owner, true)
        },
      )
    }
    if (leaf.kind is Heading(_) || (leaf.kind.is_code() && !whole_block(leaf))) &&
      leaves.get(index - 1) is Some(previous) &&
      previous.kind == Paragraph &&
      previous.text.is_empty() &&
      document.same_editing_scope(leaf.id, previous.id) {
      let next = delete_block(state, previous.id)
      return Some({
        ..next,
        current: { ..snapshot, document: next.current.document, },
      })
    }
    if leaf.kind.is_code() && !whole_block(leaf) {
      return Some(
        if leaf.text.is_empty() {
          { ..state, selected_empty_code: Some(leaf.id), }
        } else {
          state
        },
      )
    }
    if !(leaf.kind.is_list() && leaf.text.is_empty()) &&
      document.table_location(leaf.id) is Some((table, row, column)) &&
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
      let depth = leaf.kind.list_depth()
      fn in_list(item : Leaf) -> Bool {
        item.kind.is_list() && paths[item.id] == path
      }
      let list_continues = leaves.get(index + 1) is Some(next) && in_list(next)
      if leaf.text.is_empty() {
        if convert_only_empty_list_child(state, leaf) is Some(next) {
          return Some(next)
        }
        if !list_continues {
          return Some(state.apply(SetKind(Paragraph)))
        }
        if document.previous_list_sibling(leaf.id)
          is Some(Text(previous, kind, _)) &&
          kind.is_list() {
          let destination = document
            .block_leaves(list_content_id(previous))
            .last()
            .map_or(previous, block => block.id)
          return Some(
            navigate_block_boundary(
              delete_block(state, leaf.id, with_descendants=false),
              destination,
              true,
            ),
          )
        }
      }
      if leaves.get(index - 1) is Some(previous) && in_list(previous) {
        return Some(
          if previous.kind.list_depth() == depth &&
            previous.kind.list_family() == leaf.kind.list_family() {
            replace_text(
              state,
              previous.start + previous.text.length(),
              leaf.start,
              "",
              preserve_empty_code=true,
            )
          } else {
            state
          },
        )
      }
      return Some(
        if leaf.kind.list_depth() == 0 {
          indent_list(state, true)
        } else {
          state
        },
      )
    }
    let scope = document.editing_scope(leaf.id)
    if leaf.kind == Paragraph &&
      scope.get(0) is Some(Text(first, _, _)) &&
      first == leaf.id &&
      !path.is_empty() {
      return Some(exit_quote_block(state, leaf.id))
    }
    if index == 0 {
      return Some(state)
    }
    let previous = leaves[index - 1]
    if !document.same_editing_scope(leaf.id, previous.id) {
      let next = if leaf.kind == Paragraph && leaf.text.is_empty() {
        delete_block(state, leaf.id)
      } else {
        state
      }
      return Some(navigate_block_boundary(next, previous.id, true, preview?))
    }
    if leaf.kind == Paragraph && leaf.text.is_empty() && !whole_block(previous) {
      return Some(
        navigate_block_boundary(delete_block(state, leaf.id), previous.id, true),
      )
    }
    if whole_block(previous) {
      let next = if leaf.kind == Paragraph && leaf.text.is_empty() {
        delete_block(state, leaf.id)
      } else {
        state
      }
      return Some(navigate_block_boundary(next, previous.id, true, preview?))
    }
  }
  if whole_block(leaf) && offset == leaf.text.length() {
    return Some({
      ..state,
      current: select(snapshot, leaf.start, leaf.start + leaf.text.length()),
    })
  }
  None
}

///|
fn forward_delete_boundary(state : State, preview? : String) -> State? {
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
    return Some(navigate_block_boundary(state, next.id, false, preview?))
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
  preview? : String,
) -> State {
  let doc = state.current.document
  guard doc.leaves().iter().find_first(leaf => leaf.id == id) is Some(leaf) else {
    return state
  }
  let (anchor, focus) = if leaf.kind.is_atomic() || preview == Some(id) {
    (leaf.start, leaf.start + leaf.text.length())
  } else {
    let at = leaf.start + (if backwards { leaf.text.length() } else { 0 })
    (at, at)
  }
  {
    ..state,
    current: select(state.current, anchor, focus),
    selected_empty_code: if preview == Some(id) && leaf.text.is_empty() {
      Some(id)
    } else {
      state.selected_empty_code
    },
  }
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
