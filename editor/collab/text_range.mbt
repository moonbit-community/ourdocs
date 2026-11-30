///|
pub(all) struct TextRange {
  block : String
  start : Int32
  end : Int32
  text : String
}

///|
/// Persistent ranges require both original boundary characters to survive.
/// A tombstoned position can still resolve to an unrelated live insertion.
pub fn Session::resolve_text_range(
  self : Session,
  anchor : Bytes,
  focus : Bytes,
) -> TextRange? {
  self.text_range_resolver()(anchor, focus)
}

///|
/// Share the document projection across a batch of persistent ranges. Consume
/// the resolver synchronously, before editing or applying concurrent updates.
pub fn Session::text_range_resolver(
  self : Session,
) -> (Bytes, Bytes) -> TextRange? {
  let store = self.store
  let physical = entries(store)
  let ordered = ordered_entries(store, physical~)
  let leaves : Map[String, @core.Leaf] = Map([])
  for leaf in self.state.snapshot().document.leaves() {
    leaves[leaf.id] = leaf
  }
  (anchor, focus) => {
    guard valid_selection_anchor(anchor) && valid_selection_anchor(focus) else {
      return None
    }
    try {
      let start = @yrs.StickyIndex::decode_v1(anchor)
      let end = @yrs.StickyIndex::decode_v1(focus)
      guard start.assoc == @yrs.After &&
        end.assoc == @yrs.Before &&
        start.is_relative() &&
        end.is_relative() else {
        return None
      }
      guard resolve_sticky_selection(store, start, end, physical~, ordered~)
        is Some(selection) &&
        selection.anchor.block == selection.focus.block else {
        return None
      }
      let first = selection.anchor.offset
      let last = selection.focus.offset
      guard leaves.get(selection.anchor.block) is Some(leaf) &&
        !leaf.kind.is_atomic() &&
        first >= 0 &&
        last > first &&
        last <= leaf.text.length() else {
        return None
      }
      // Projecting back only returns live item identities. Exact equality
      // rejects deleted or replaced boundaries without scanning edit history.
      guard projected_point_anchor(
          store,
          physical,
          ordered,
          selection.anchor,
          After,
        ) ==
        start &&
        projected_point_anchor(
          store,
          physical,
          ordered,
          selection.focus,
          Before,
        ) ==
        end else {
        return None
      }
      Some({
        block: leaf.id,
        start: leaf.start + first,
        end: leaf.start + last,
        text: leaf.text[first:last].to_owned(),
      })
    } catch {
      _ => None
    }
  }
}
