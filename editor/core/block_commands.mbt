///|
/// Remove the requested leaf rather than merging a neighbor into its identity.
fn delete_block(state : State, id : String) -> State {
  let doc = state.current.document
  let leaves = doc.leaves()
  guard leaves.iter().find_first(leaf => leaf.id == id) is Some(target) else {
    return state
  }
  if leaves.length() == 1 {
    let commands : Array[Command] = [
      Select(0, target.text.length()),
      Insert(""),
      SetKind(Paragraph),
    ]
    if !doc.quote_paths()[id].is_empty() {
      commands.push(ToggleQuote)
    }
    let mut next = state
    let operations = []
    for command in commands {
      next = next.apply(command)
      operations.append(next.operations)
    }
    return { ..next, operations, }
  }
  fn walk(blocks : Array[Block]) -> Array[Block] {
    blocks
    .iter()
    .filter_map(block => {
      match block {
        Text(key, _, _) if key == id => None
        Quote(key, children) => {
          let rest = walk(children)
          if rest.is_empty() {
            None
          } else {
            Some(Quote(key, rest))
          }
        }
        _ => Some(block)
      }
    })
    .to_array()
  }
  let document : Document = { blocks: walk(doc.blocks), }
  let selection = {
    anchor: document.point_at(target.start),
    focus: document.point_at(target.start),
  }
  record(state, { document, selection, marks: [], }, state.next_id, [
    RemoveTextBlock(id),
  ])
}

///|
/// Preserve rich runs, kind and quote ancestry while assigning a fresh identity.
fn duplicate_block(state : State, id : String) -> State {
  let doc = state.current.document
  guard doc.leaves().iter().find_first(leaf => leaf.id == id) is Some(leaf) else {
    return state
  }
  let (next_id, next) = fresh_id(doc, state.next_id, state.prefix)
  fn walk(blocks : Array[Block]) -> Array[Block] {
    let result = []
    for block in blocks {
      match block {
        Text(key, kind, runs) if key == id => {
          result.push(block)
          result.push(Text(next_id, kind, runs.copy()))
        }
        Quote(key, children) => result.push(Quote(key, walk(children)))
        _ => result.push(block)
      }
    }
    result
  }
  let document : Document = { blocks: walk(doc.blocks), }
  let selection = {
    anchor: Point::{ block: next_id, offset: leaf.text.length(), },
    focus: Point::{ block: next_id, offset: leaf.text.length(), },
  }
  record(state, { ..state.current, document, selection, }, next, [
    DuplicateTextBlock(id, next_id),
  ])
}
