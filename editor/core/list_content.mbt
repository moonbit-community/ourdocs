///|
/// List content shares the quote path representation. The owner supplies the
/// container identity so concurrent creation always refers to the same scope.
pub fn list_content_id(owner : String) -> String {
  "list-content/" + owner
}

///|
pub fn list_content_owner(id : String) -> String? {
  if id.has_prefix("list-content/") {
    Some(id[13:].to_owned())
  } else {
    None
  }
}

///|
fn modified_enter(state : State) -> State {
  if state.composing {
    return state
  }
  let doc = state.current.document
  let { anchor, focus, } = state.current.selection
  let scope = doc.editing_scope(focus.block)
  if doc.quote_paths()[focus.block].last().bind(list_content_owner)
    is Some(owner) &&
    scope.last() is Some(Text(id, _, _)) &&
    id == focus.block &&
    doc.block(owner) is Some(Text(_, kind, runs)) &&
    kind.is_list() &&
    anchor.block == focus.block {
    let end = doc.offset_of({
      block: owner,
      offset: runs.map(run => run.text).join("").length(),
    })
    return { ..state, current: select(state.current, end, end), }.apply(
      Insert("\n"),
    )
  }
  if doc.block(focus.block) is Some(Text(owner, kind, _)) &&
    kind.is_list() &&
    anchor.block == owner {
    let container = list_content_id(owner)
    if doc.block_leaves(container).get(0) is Some(first) {
      return navigate_block_boundary(state, first.id, false)
    }
    let inserted = insert_sibling(state, owner, Paragraph, true)
    let child = inserted.current.selection.focus.block
    fn wrap(blocks : Array[Block]) -> Array[Block] {
      blocks.map(block => {
        match block {
          Text(id, _, _) if id == child => Quote(container, [block])
          Quote(id, children) => Quote(id, wrap(children))
          Table(id, data) => Table(id, data.map_cells(id, wrap))
          _ => block
        }
      })
    }
    let document : Document = {
      blocks: wrap(inserted.current.document.blocks),
    }
    if document.validate() is Some(_) {
      return state
    }
    return record(
      inserted,
      { ..inserted.current, document, },
      inserted.next_id,
      [
        ..inserted.operations,
        SetQuotePath(child, document.quote_paths()[child]),
      ],
    )
  }
  if state.current.document.block(focus.block) is Some(Text(_, kind, _)) &&
    kind.is_code() {
    state.apply(ExitCode)
  } else {
    state.apply(Insert("\n"))
  }
}
