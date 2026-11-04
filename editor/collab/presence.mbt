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
    let a = @yrs.StickyIndex::decode_v1(anchor).get_offset(self.store.doc)
    let b = @yrs.StickyIndex::decode_v1(focus).get_offset(self.store.doc)
    guard a is Some(a) &&
      b is Some(b) &&
      a.branch == @yrs.Root("ourdocs.blocks.v1") &&
      b.branch == a.branch else {
      return None
    }
    Some({
      anchor: domain_point(self.store, a.index),
      focus: domain_point(self.store, b.index),
    })
  } catch {
    _ => None
  }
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
