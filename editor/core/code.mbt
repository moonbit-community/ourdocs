///|
pub let code_languages : Array[String] = [
  "text", "moonbit", "javascript", "typescript", "json", "python", "bash",
]

///|
fn indent_code(state : State, outdent : Bool) -> State {
  if state.composing {
    return state
  }
  let snapshot = state.current
  let point = snapshot.selection.focus
  guard point.block == snapshot.selection.anchor.block else { return state }
  let leaf = snapshot.document
    .leaves()
    .iter()
    .find_first(leaf => leaf.id == point.block)
    .unwrap()
  guard leaf.kind is CodeBlock(_) else { return state }
  let a = snapshot.selection.anchor.offset
  let b = point.offset
  let left = a.min(b)
  let right = a.max(b)
  if left == right && !outdent {
    return replace_text(state, leaf.start + left, leaf.start + right, "  ")
  }
  let starts = [0]
  for i in 0..<leaf.text.length() {
    if leaf.text.unsafe_get(i) == 10 {
      starts.push(i + 1)
    }
  }
  let changed = starts.filter(at => {
    at <= right &&
    (at == 0 || at < right || left == right) &&
    (at >= left || (at <= left && !leaf.text[at:left].contains("\n")))
  })
  let mut next = state
  let operations = []
  let mut anchor = a
  let mut focus = b
  for at in changed.rev_iter() {
    let remove = if outdent {
      if leaf.text[at:].has_prefix("\t") {
        1
      } else if leaf.text[at:].has_prefix("  ") {
        2
      } else if leaf.text[at:].has_prefix(" ") {
        1
      } else {
        0
      }
    } else {
      0
    }
    let insert = if outdent { "" } else { "  " }
    if remove == 0 && insert.is_empty() {
      continue
    }
    next = replace_text(next, leaf.start + at, leaf.start + at + remove, insert)
    operations.append(next.operations)
    let delta = insert.length() - remove
    if a >= at {
      anchor += delta.max(-(a - at).min(remove))
    }
    if b >= at {
      focus += delta.max(-(b - at).min(remove))
    }
  }
  next = next.apply(Select(leaf.start + anchor, leaf.start + focus))
  { ..next, operations, }
}

///|
fn exit_code(state : State) -> State {
  if state.composing {
    return state
  }
  let point = state.current.selection.focus
  let leaf = state.current.document
    .leaves()
    .iter()
    .find_first(leaf => leaf.id == point.block)
    .unwrap()
  guard leaf.kind is CodeBlock(_) else { return state }
  let at = leaf.start + leaf.text.length()
  replace_text(state, at, at, "\n", parts=["", ""])
}
