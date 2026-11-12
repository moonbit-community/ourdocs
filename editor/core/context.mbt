///|
/// Block capabilities are shared by command planning and contextual controls.
pub fn TextKind::supports_inline_formatting(self : TextKind) -> Bool {
  !self.is_atomic() && !(self is CodeBlock(_))
}

///|
/// Half-open selections exclude an adjacent block touched only at its edge.
pub fn Snapshot::selected_leaves(self : Snapshot) -> Array[Leaf] {
  let (start, end) = selected_bounds(self)
  self.document
  .leaves()
  .filter(leaf => {
    if start == end {
      leaf.id == self.selection.focus.block
    } else {
      leaf.start < end && leaf.start + leaf.text.length() > start
    }
  })
}

///|
pub fn Snapshot::supports_inline_formatting(self : Snapshot) -> Bool {
  let leaves = self.selected_leaves()
  !leaves.is_empty() &&
  leaves.all(leaf => leaf.kind.supports_inline_formatting())
}
