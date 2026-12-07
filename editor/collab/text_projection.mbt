///|
fn Store::index_text(self : Store) -> Unit {
  if self.indexes_text {
    return
  }
  self.indexes_text = true
  let text = self.text
  text.index_positions()
  self.doc.observe_after_transaction("ourdocs.block-projection", txn => {
    if self.prior_entries is Some(previous) {
      let current = txn
        .text_change_bounds(text)
        .bind(bounds => self.project_changed_block(previous, bounds))
      self.prior_entries = current
      self.entry_cache = current
    }
  })
}

///|
// Text-only changes are eligible when both revisions stay inside one physical
// block. Rebuild structural edits, formatting changes and duplicate markers
// from the authoritative text sequence.
fn Store::project_changed_block(
  self : Store,
  previous : Array[Entry],
  bounds : @yrs.TextChangeBounds,
) -> Array[Entry]? {
  let { start, before_end, after_end, } = bounds
  if start == before_end && start == after_end {
    return Some(previous)
  }
  guard !previous.is_empty() &&
    previous.all(entry => entry.pieces.length() == 1) else {
    return None
  }
  let after_block = for low = 0, high = previous.length(); low < high; {
    let middle = low + (high - low) / 2
    if previous[middle].marker < start {
      continue middle + 1, high
    } else {
      continue low, middle
    }
  } nobreak {
    low
  }
  guard after_block > 0 else { return None }
  let slot = after_block - 1
  let block = previous[slot]
  guard !block.kind.is_atomic() else { return None }
  let content_start = block.marker + 1
  let length = block.runs.fold(init=0, (total, run) => total + run.text.length())
  let content_end = content_start + length
  let shift = after_end - before_end
  guard before_end <= content_end && content_end + shift <= self.text.length() else {
    return None
  }
  let runs : Array[@core.Run] = []
  for chunk in self.text.to_delta_range(content_start, content_end + shift) {
    guard chunk.insert is Value(String(value)) else { return None }
    runs.push({ text: value, marks: marks_of(chunk.attributes), })
  }
  guard runs.fold(init=0, (total, run) => total + run.text.length()) ==
    length + shift else {
    return None
  }
  let updated = previous.copy()
  updated[slot] = { ..block, runs, pieces: [{ ..block.pieces[0], runs, }], }
  if shift != 0 {
    for i in after_block..<updated.length() {
      let entry = updated[i]
      updated[i] = {
        ..entry,
        marker: entry.marker + shift,
        pieces: [{ ..entry.pieces[0], marker: entry.marker + shift, }],
      }
    }
  }
  Some(updated)
}
