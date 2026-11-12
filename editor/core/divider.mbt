///|
/// Insert a sibling marker without rewriting the reference leaf's characters.
fn insert_sibling(
  state : State,
  reference : String,
  kind : TextKind,
  after : Bool,
) -> State {
  let doc = state.current.document
  let (id, counter) = fresh_id(doc, state.next_id, state.prefix)
  fn walk(blocks : Array[Block]) -> Array[Block] {
    let out = []
    for block in blocks {
      match block {
        Text(key, _, _) if key == reference => {
          if !after {
            out.push(Text(id, kind, []))
          }
          out.push(block)
          if after {
            out.push(Text(id, kind, []))
          }
        }
        Quote(key, children) => out.push(Quote(key, walk(children)))
        _ => out.push(block)
      }
    }
    out
  }
  let document : Document = { blocks: walk(doc.blocks), }
  let point : Point = { block: id, offset: 0, }
  record(
    state,
    { document, selection: { anchor: point, focus: point, }, marks: [], },
    counter,
    [InsertTextBlock(reference, id, kind, after)],
  )
}

///|
/// Empty blocks become an atom; existing content is preserved above it.
fn insert_atomic(state : State, kind : TextKind) -> State {
  if state.composing {
    return state
  }
  let leaf = state.current.document
    .leaves()
    .iter()
    .find_first(leaf => leaf.id == state.current.selection.focus.block)
    .unwrap()
  let inserted = if leaf.text.is_empty() {
    let document : Document = {
      blocks: set_kind(state.current.document.blocks, Set([leaf.id]), kind),
    }
    let point : Point = { block: leaf.id, offset: 0, }
    record(
      state,
      { document, selection: { anchor: point, focus: point, }, marks: [], },
      state.next_id,
      [SetBlockKind(leaf.id, kind)],
    )
  } else {
    let group = state.current.document.list_subtree(leaf.id)
    insert_sibling(state, group.last().unwrap(), kind, true)
  }
  let next = insert_sibling(
    inserted,
    inserted.current.selection.focus.block,
    Paragraph,
    true,
  )
  { ..next, operations: [..inserted.operations, ..next.operations], }
}

///|
fn exit_atomic(state : State) -> State {
  let id = state.current.selection.focus.block
  insert_sibling(state, id, Paragraph, true)
}

///|
fn atomic_to_paragraph(state : State, id : String) -> State {
  let document : Document = {
    blocks: set_kind(state.current.document.blocks, Set([id]), Paragraph),
  }
  let selection = {
    anchor: document.point_at(
      document.offset_of(state.current.selection.anchor),
    ),
    focus: document.point_at(document.offset_of(state.current.selection.focus)),
  }
  record(state, { document, selection, marks: [], }, state.next_id, [
    SetBlockKind(id, Paragraph),
  ])
}

///|
fn insert_divider(state : State) -> State {
  insert_atomic(state, Divider)
}

///|
fn insert_image(state : State, attrs : ImageAttributes) -> State {
  if !attrs.valid() {
    return state
  }
  insert_atomic(state, Image(attrs))
}
