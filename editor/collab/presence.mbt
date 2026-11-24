///|
/// Transport-owned peer state; positions are encoded yrs relative anchors.
#derive(Eq)
pub(all) struct RemoteSelection {
  id : Int32
  name : String
  color : Int32
  anchor : Bytes
  focus : Bytes
}

///|
#derive(Eq, ToJson)
pub(all) struct RemoteCursor {
  id : Int32
  name : String
  color : Int32
  anchor : Int32
  focus : Int32
}

///|
pub fn Session::selection_anchors(self : Session) -> (Bytes, Bytes) {
  let anchors = self.store.anchors(self.state.snapshot().selection)
  (anchors.anchor.encode_v1(), anchors.focus.encode_v1())
}

///|
/// Validate syntax without requiring an anchor's causal update to be present.
pub fn valid_selection_anchor(bytes : Bytes) -> Bool {
  if bytes.is_empty() || bytes.length() > 128 {
    return false
  }
  try {
    @yrs.StickyIndex::decode_v1(bytes) |> ignore
    true
  } catch {
    _ => false
  }
}

///|
pub fn Session::resolve_selection(
  self : Session,
  anchor : Bytes,
  focus : Bytes,
) -> @core.Selection? {
  if !valid_selection_anchor(anchor) || !valid_selection_anchor(focus) {
    return None
  }
  try {
    let start = @yrs.StickyIndex::decode_v1(anchor)
    let end = @yrs.StickyIndex::decode_v1(focus)
    resolve_sticky_selection(self.store, start, end)
  } catch {
    _ => None
  }
}

///|
fn resolve_sticky_selection(
  store : Store,
  start : @yrs.StickyIndex,
  end : @yrs.StickyIndex,
  physical? : Array[Entry],
  ordered? : Array[Entry],
) -> @core.Selection? {
  guard start.get_offset(store.doc) is Some(a) &&
    end.get_offset(store.doc) is Some(b) &&
    a.branch == @yrs.Root("ourdocs.blocks.v1") &&
    b.branch == a.branch else {
    return None
  }
  let physical = physical.unwrap_or_else(() => entries(store))
  let ordered = ordered.unwrap_or_else(() => ordered_entries(store, physical~))
  Some({
    anchor: domain_point(store, a.index, start, physical~, ordered~),
    focus: domain_point(store, b.index, end, physical~, ordered~),
  })
}

///|
pub fn Session::set_remote_selections(
  self : Session,
  peers : Array[RemoteSelection],
) -> Unit {
  if self.disposed || self.peers == peers {
    return
  }
  self.peers = peers.copy()
  self.publish()
}

///|
pub fn Session::set_focused(self : Session, focused : Bool) -> Unit {
  if self.disposed || self.focused == focused {
    return
  }
  self.focused = focused
  if !focused {
    self.typing = None
    self.state = self.state.end_input_sequence()
  }
  self.publish()
}

///|
pub fn Session::is_focused(self : Session) -> Bool {
  self.focused
}

///|
fn Session::remote_cursors(self : Session) -> Array[RemoteCursor] {
  if self.state.is_composing() {
    return []
  }
  let document = self.state.snapshot().document
  self.peers
  .iter()
  .filter_map(peer => {
    self
    .resolve_selection(peer.anchor, peer.focus)
    .map(selection => RemoteCursor::{
      id: peer.id,
      name: peer.name,
      color: peer.color,
      anchor: document.offset_of(selection.anchor),
      focus: document.offset_of(selection.focus),
    })
  })
  .to_array()
}

///|
pub extend RemoteSelection with Eq::{equal, not_equal}

///|
pub extend RemoteCursor with Eq::{equal, not_equal}

///|
pub extend RemoteCursor with ToJson::{to_json}

///|
/// UI forms capture the selected text rather than absorbing insertions at its
/// leading boundary. Awareness/local caret anchoring keeps its own association.
pub fn Session::selection_range_anchors(
  self : Session,
  start? : Int32,
  end? : Int32,
) -> (Bytes, Bytes) {
  let document = self.state.snapshot().document
  let current = self.state.snapshot().selection
  let a = start.unwrap_or(document.offset_of(current.anchor))
  let b = end.unwrap_or(document.offset_of(current.focus))
  let selection : @core.Selection = {
    anchor: document.point_at(a),
    focus: document.point_at(b),
  }
  if a == b {
    // At the end of the CRDT text there is no following item to anchor to.
    let caret = point_anchor(self.store, selection.anchor, Before).encode_v1()
    return (caret, caret)
  }
  let start = if a <= b { selection.anchor } else { selection.focus }
  let end = if a <= b { selection.focus } else { selection.anchor }
  let anchor = point_anchor(self.store, start, After)
  let focus = point_anchor(self.store, end, Before)
  (anchor.encode_v1(), focus.encode_v1())
}
