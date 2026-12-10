///|
/// Insert a sibling marker without rewriting the reference leaf's characters.
fn insert_sibling(
  state : State,
  reference : String,
  kind : TextKind,
  after : Bool,
) -> State {
  let doc = state.current.document
  let leaves = doc.block_leaves(reference)
  guard !leaves.is_empty() else { return state }
  let boundary = if after { leaves.last().unwrap().id } else { leaves[0].id }
  let ancestry = doc.quote_paths()[boundary]
  let scope = if doc.block(reference) is Some(Text(_, _, _)) {
    ancestry
  } else {
    ancestry[:ancestry.search(reference).unwrap()].to_owned()
  }
  let (id, counter) = fresh_id(doc, state.next_id, state.prefix)
  fn walk(blocks : Array[Block]) -> Array[Block] {
    let out = []
    for block in blocks {
      match block {
        _ if block.id() == reference => {
          if !after {
            out.push(Text(id, kind, []))
          }
          out.push(block)
          if after {
            out.push(Text(id, kind, []))
          }
        }
        Quote(key, children) => out.push(Quote(key, walk(children)))
        Table(key, data) => out.push(Table(key, data.map_cells(key, walk)))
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
    [InsertTextBlock(boundary, id, kind, after), SetQuotePath(id, scope)],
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
fn block_to_paragraph(state : State, id : String) -> State {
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

///|
fn insert_math_block(state : State, source : String) -> State {
  if source.length() > 4096 || source.contains("\u0000") {
    return state
  }
  insert_atomic(state, MathBlock(source))
}

///|
fn update_math_block(state : State, id : String, source : String) -> State {
  if state.composing || source.length() > 4096 || source.contains("\u0000") {
    return state
  }
  let document = state.current.document
  guard document.block(id) is Some(Text(_, MathBlock(previous), _)) &&
    previous != source else {
    return state
  }
  let updated : Document = {
    blocks: set_kind(document.blocks, Set([id]), MathBlock(source)),
  }
  record(state, { ..state.current, document: updated, }, state.next_id, [
    SetBlockKind(id, MathBlock(source)),
  ])
}
