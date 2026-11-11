///|
/// Toolbar state reflects every selected run, including reversed selections.
pub fn Snapshot::selection_marks(self : Snapshot) -> Array[Mark] {
  let (start, end) = selected_bounds(self)
  if start == end {
    return self.marks.copy()
  }
  let runs : Array[Run] = []
  for leaf in self.document.leaves() {
    runs.append(
      slice_runs(
        leaf.runs,
        (start - leaf.start).max(0),
        (end - leaf.start).max(0),
      ),
    )
  }
  guard !runs.is_empty() else { return [] }
  let first = runs[0]
  first.marks.filter(mark => runs.iter().all(run => run.marks.contains(mark)))
}
