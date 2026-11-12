///|
/// A single block-boundary policy serves all input paths and atomic block kinds.
/// Structural text kinds step down first. Plain empty paragraphs are removed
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
    if leaf.kind is Heading(_) || leaf.kind is CodeBlock(_) {
      return Some(state.apply(SetKind(Paragraph)))
    }
    if leaf.kind.is_list() {
      return Some(indent_list(state, true))
    }
    if leaf.kind == Paragraph &&
      !snapshot.document.quote_paths()[leaf.id].is_empty() {
      return Some(exit_quote_block(state, leaf.id))
    }
    let index = leaves.filter(item => item.start < leaf.start).length()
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
