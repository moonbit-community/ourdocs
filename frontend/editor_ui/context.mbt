///|
#derive(Eq)
priv enum SelectionContext {
  Caret
  RichText
  SourceText
  Objects
  Mixed
}

///|
fn selection_context(snapshot : @core.Snapshot) -> SelectionContext {
  if snapshot.selection.anchor == snapshot.selection.focus {
    return Caret
  }
  let leaves = snapshot.selected_leaves()
  if snapshot.supports_inline_formatting() {
    RichText
  } else if leaves.all(leaf => leaf.kind is CodeBlock(_)) {
    SourceText
  } else if leaves.all(leaf => leaf.kind.is_atomic()) {
    Objects
  } else {
    Mixed
  }
}
