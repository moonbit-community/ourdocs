///|
pub fn Document::has_trailing_paragraph(self : Document) -> Bool {
  match self.blocks.last() {
    Some(Text(_, Paragraph, runs)) => runs.all(run => run.text.is_empty())
    _ => false
  }
}

///|
/// Reuse an empty root paragraph or append one outside the final container.
/// Focusing existing prose emits no shared operation or undo item.
fn ensure_trailing_paragraph(state : State) -> State {
  if state.composing {
    return state
  }
  let doc = state.current.document
  let last = doc.leaves().last().unwrap()
  if doc.has_trailing_paragraph() {
    let point : Point = { block: last.id, offset: 0, }
    return {
      ..state,
      current: {
        document: doc,
        selection: { anchor: point, focus: point, },
        marks: [],
      },
    }
  }
  let (id, counter) = fresh_id(doc, state.next_id, state.prefix)
  let document : Document = { blocks: [..doc.blocks, Text(id, Paragraph, [])], }
  let point : Point = { block: id, offset: 0, }
  let operations : Array[Operation] = [
    InsertTextBlock(last.id, id, Paragraph, true),
  ]
  if !doc.quote_paths()[last.id].is_empty() {
    operations.push(SetQuotePath(id, []))
  }
  record(
    state,
    { document, selection: { anchor: point, focus: point, }, marks: [], },
    counter,
    operations,
  )
}
