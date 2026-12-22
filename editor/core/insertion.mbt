///|
/// Sibling insertion targets a stable block, outside its list subtree when below.
/// Quoting belongs to the new block only; source text and identity are untouched.
#derive(Eq, Debug)
pub(all) struct BlockInsertion {
  reference : String
  kind : TextKind
  after : Bool
  quoted : Bool
}

///|
fn insert_block(state : State, insertion : BlockInsertion) -> State {
  if state.composing {
    return state
  }
  let doc = state.current.document
  guard doc.block(insertion.reference) is Some(source) else { return state }
  let kind = insertion.kind
  if (kind is Heading(level) && (level < 1 || level > 4)) ||
    (kind.code_language() is Some(language) && !is_code_language(language)) ||
    !valid_code_filename(kind.code_filename()) ||
    !kind.code_height().valid() ||
    (kind is Image(attrs) && !attrs.valid()) ||
    (kind is Attachment(attrs) && !attrs.valid()) ||
    (
      kind is MathBlock(source) &&
      (source.length() > 4096 || source.contains("\u0000"))
    ) ||
    (kind is NestedList(_, depth) && (depth < 1 || depth > max_list_depth)) ||
    (
      kind.is_todo() &&
      (kind.list_depth() < 0 || kind.list_depth() > max_list_depth)
    ) ||
    (kind.todo_due() is Some(due) && !due.valid()) {
    return state
  }
  let reference = if source is Text(id, _, _) && insertion.after {
    doc.list_subtree(id).last().unwrap()
  } else {
    insertion.reference
  }
  let kind = match source {
    Text(_, previous, _) if kind.is_list() && previous.is_list() =>
      kind.with_list_depth(previous.list_depth())
    _ => kind
  }
  let inserted = insert_sibling(state, reference, kind, insertion.after)
  if !insertion.quoted {
    return inserted
  }
  let before = inserted.current.document
  let id = inserted.current.selection.focus.block
  let (quote, counter) = fresh_id(before, inserted.next_id, inserted.prefix)
  fn wrap(blocks : Array[Block]) -> Array[Block] {
    blocks.map(block => {
      match block {
        Text(key, _, _) if key == id => Quote(quote, [block])
        Quote(key, children) => Quote(key, wrap(children))
        Table(key, data) => Table(key, data.map_cells(key, wrap))
        _ => block
      }
    })
  }
  let document : Document = { blocks: wrap(before.blocks), }
  let result = record(
    inserted,
    { ..inserted.current, document, },
    counter,
    path_operations(before, document),
  )
  { ..result, operations: [..inserted.operations, ..result.operations], }
}

///|
pub extend BlockInsertion with Eq::{equal, not_equal}

///|
pub extend BlockInsertion with @debug.Debug::{to_repr}
