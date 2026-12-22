///|
/// Local UI state. No shared handles escape into the domain document or view.
#derive(Eq)
pub(all) struct View {
  snapshot : @core.Snapshot
  mermaid_sizes : Map[String, (Int32, Int32)]
  read_only : Bool
  composing : Bool
  can_undo : Bool
  can_redo : Bool
  peers : Array[RemoteCursor]
  selected_empty_code : String?
  empty_inline_code_points : Array[@core.Point]
  empty_inline_code_side : @core.EmptyInlineCodeSide?
}

///|
pub struct Session {
  store : Store
  mut state : @core.State
  pending : Array[Bytes]
  listeners : Map[String, () -> Unit]
  mut peers : Array[RemoteSelection]
  mut focused : Bool
  mut grouping : Bool
  mut typing : (Double, @core.Point)?
  priv mut paste_choice : PasteChoice?
  priv mut next_paste_choice : Int32
  mut disposed : Bool
}

///|
priv struct PasteChoice {
  token : Int32
  plain : String?
  markdown : @core.Fragment?
  selection : @core.Selection
  original_bounds : (Int32, Int32)
}

///|
pub fn Session::new(
  client_id~ : UInt64,
  initial~ : @core.Document,
  read_only~ : Bool = false,
) -> Result[Session, String] {
  match Store::new(client_id~, initial~) {
    Ok(store) => Ok(make_session(store, client_id, read_only))
    Err(error) => Err(error)
  }
}

///|
/// Join an existing document from a full update. Bootstrap once, then import
/// that update on other replicas; independently bootstrapped trees are distinct.
pub fn Session::join(
  client_id~ : UInt64,
  update : Bytes,
  read_only~ : Bool = false,
) -> Result[Session, String] {
  let store = match Store::new(client_id~) {
    Ok(store) => store
    Err(error) => return Err(error)
  }
  match store.receive(update) {
    Err(error) => {
      store.destroy()
      Err(error)
    }
    Ok(_) =>
      if entries(store).is_empty() {
        store.destroy()
        Err("Initial update does not contain a block document.")
      } else if store.document(cache_entries=true).validate() is Some(error) {
        store.destroy()
        Err(error)
      } else {
        Ok(make_session(store, client_id, read_only))
      }
  }
}

///|
fn make_session(store : Store, client_id : UInt64, read_only : Bool) -> Session {
  let state = @core.State::new(
    store.document(cache_entries=true),
    read_only~,
    prefix=client_id.to_string(),
  ).unwrap()
  {
    store,
    state,
    pending: [],
    listeners: Map([]),
    peers: [],
    focused: false,
    grouping: false,
    typing: None,
    paste_choice: None,
    next_paste_choice: 0,
    disposed: false,
  }
}

///|
pub fn Session::view(self : Session) -> View {
  {
    snapshot: self.state.snapshot(),
    mermaid_sizes: self.store.mermaid_sizes(),
    peers: self.remote_cursors(),
    read_only: self.state.is_read_only(),
    composing: self.state.is_composing(),
    selected_empty_code: self.state.selected_empty_code(),
    empty_inline_code_points: self.state.empty_inline_code_points(),
    empty_inline_code_side: self.state.empty_inline_code_side(),
    can_undo: !self.state.is_read_only() &&
    !self.state.is_composing() &&
    self.store.can_undo(),
    can_redo: !self.state.is_read_only() &&
    !self.state.is_composing() &&
    self.store.can_redo(),
  }
}

///|
/// Check a structural drop using the current planner without committing it.
pub fn Session::would_move_block(
  self : Session,
  command : @core.Command,
) -> Bool {
  !self.disposed &&
  !self.state.is_composing() &&
  (command is MoveBlockTo(_, _) || command is MoveHeadingSectionTo(_, _)) &&
  !self.state.apply(command).operations().is_empty()
}

///|
fn Session::publish(self : Session) -> Unit {
  for _, listener in self.listeners.copy() {
    listener()
  }
}

///|
fn is_typing_replacement(
  operations : Array[@core.Operation],
  selection : @core.Selection,
) -> Bool {
  match operations {
    [ReplaceRange(left, right, text, _, [])]
    | [ReplaceParts(left, right, [text], _, [])] =>
      left.block == right.block &&
      (
        (left == selection.anchor && right == selection.focus) ||
        (right == selection.anchor && left == selection.focus)
      ) &&
      !text.is_empty() &&
      !text.contains("\n") &&
      !text.contains("\u2028")
    _ => false
  }
}

///|
fn Session::empty_inline_code_anchors(
  self : Session,
) -> Array[(@core.Point, @yrs.StickyIndex)] {
  self.state
  .empty_inline_code_points()
  .map(point => (point, point_anchor(self.store, point, Before)))
}

///|
fn Session::refresh_at_anchors(
  self : Session,
  selection : @core.Selection,
  empty_codes : Array[(@core.Point, @yrs.StickyIndex)],
  closed_code? : @core.Point,
) -> @core.State {
  let store = self.store
  self.state.refresh(
    store.document(cache_entries=true),
    selection,
    empty_inline_code_points=empty_codes.map(item => {
      let (point, anchor) = item
      if Some(point) == closed_code {
        None
      } else {
        anchor
        .get_offset(store.doc)
        .map(offset => domain_point(store, offset.index, anchor))
      }
    }),
  )
}

///|
/// `typed_at` is a monotonic millisecond timestamp for direct text input.
pub fn Session::dispatch(
  self : Session,
  command : @core.Command,
  typed_at? : Double,
  markdown~ : Bool = true,
) -> Unit {
  if self.disposed {
    return
  }
  if command == @core.BeginComposition {
    self.store.break_undo_group()
  }
  let previous = self.state.snapshot()
  let allowed = !self.state.is_read_only() && !self.state.is_composing()
  let mut selection = previous.selection
  let mut typing = None
  let next = match command {
    Undo | Redo if allowed => {
      let empty_codes = self.empty_inline_code_anchors()
      let (selection, change) = self.store.travel_history(
        previous.selection,
        redo=command == Redo,
      )
      let closed_code = if change is Some(Close(point)) {
        Some(point)
      } else {
        None
      }
      let refreshed = self
        .refresh_at_anchors(selection, empty_codes, closed_code?)
        .end_input_sequence()
      if change is Some(Open(point, marks)) {
        refreshed.open_empty_inline_code(point, marks)
      } else {
        refreshed
      }
    }
    _ => {
      let mut next = self.state
      for index, step in self.state.input_steps(command, markdown~) {
        let operations = step.operations()
        let planned = step.snapshot()
        let empty_code = match operations {
          [ReplaceRange(left, right, "", _, [])] if left.block == right.block &&
            left == planned.selection.focus &&
            step.empty_inline_code_side() is Some(Inside) =>
            Some((left, planned.marks, true))
          [ReplaceRange(left, right, text, marks, [])] if left == right &&
            left == selection.focus &&
            !text.is_empty() &&
            next.empty_inline_code_side() is Some(Inside | Selected) &&
            step.empty_inline_code_side() is None => Some((left, marks, false))
          _ => None
        }
        // Only the literal input can join a typing run. Markdown conversions
        // must remain separate so undo can recover the complete source.
        let time = match typed_at {
          Some(now) if index == 0 &&
            allowed &&
            command is InputText(_, _, _) &&
            is_typing_replacement(operations, selection) => Some(now)
          _ => None
        }
        let adjacent = match (self.typing, time) {
          (Some((last, caret)), Some(now)) =>
            selection.anchor == caret &&
            selection.focus == caret &&
            now >= last &&
            now - last < 500.0
          _ => false
        }
        self.store.commit(
          operations,
          selection,
          merge=self.state.is_composing() || self.grouping || adjacent,
          empty_code?,
        )
        selection = planned.selection
        typing = time.map(now => (now, selection.focus))
        next = step.refresh(self.store.document(cache_entries=true), selection)
      }
      next
    }
  }
  self.state = next
  // The browser may reassert the existing selection after input.
  if self.paste_choice is Some(_) &&
    !(command is Select(_, _) && next.snapshot().selection == previous.selection) {
    self.paste_choice = None
  }
  // The browser reasserts its selection after each committed text update.
  if !(command is Select(_, _) && selection == previous.selection) {
    self.typing = typing
  }
  if command == EndComposition || command is SetReadOnly(_) {
    self.store.break_undo_group()
    let packets = self.pending.copy()
    self.pending.clear()
    for packet in packets {
      self.receive(packet) |> ignore
    }
  }
  self.publish()
}

///|
/// Remote packets wait until composition ends. The local IME buffer stays
/// coherent; afterward relative anchors recover the selection across imports.
pub fn Session::receive(self : Session, update : Bytes) -> Result[Unit, String] {
  if self.disposed {
    return Err("Editor session has been disposed.")
  }
  if self.state.is_composing() {
    self.pending.push(update)
    return Ok(())
  }
  let anchors = self.store.anchors(self.state.snapshot().selection)
  let empty_codes = self.empty_inline_code_anchors()
  match self.store.receive(update) {
    Err(error) => Err(error)
    Ok(transaction) => {
      // The visible document can stay identical while a peer replaces the
      // pasted characters. The original paste's undo item may then be empty.
      if self.paste_choice is Some(_) &&
        (
          !transaction.insertions().is_empty() ||
          !transaction.deletions().is_empty()
        ) {
        self.paste_choice = None
      }
      self.state = self.refresh_at_anchors(
        self.store.resolve(anchors),
        empty_codes,
      )
      self.publish()
      Ok(())
    }
  }
}

///|
/// Index the shared text for interactive editing after the initial load.
pub fn Session::index_text(self : Session) -> Unit {
  if !self.disposed {
    self.store.index_text()
  }
}

///|
pub fn Session::observe(
  self : Session,
  key : String,
  callback : () -> Unit,
) -> Unit {
  self.listeners[key] = callback
}

///|
pub fn Session::unobserve(self : Session, key : String) -> Unit {
  self.listeners.remove(key) |> ignore
}

///|
pub fn Session::observe_updates(
  self : Session,
  key : String,
  callback : (Bytes) -> Unit,
) -> Unit {
  self.store.observe(key, callback)
}

///|
pub fn Session::unobserve_updates(self : Session, key : String) -> Unit {
  self.store.unobserve(key)
}

///|
pub fn Session::export_update(self : Session) -> Bytes {
  self.store.export_update()
}

///|
/// Combine incremental packets for replay against a cached document baseline.
pub fn merge_updates(updates : Array[Bytes]) -> Result[Bytes, String] {
  Ok(@yrs.merge_updates_v1(updates)) catch {
    _ => Err("Invalid collaborative update.")
  }
}

///|
pub fn Session::state_vector(self : Session) -> Bytes {
  self.store.state_vector()
}

///|
/// Offer alternate commands for the immediately preceding clipboard edit.
pub fn Session::prepare_paste_choice(
  self : Session,
  original_bounds : (Int32, Int32),
  plain? : String,
  markdown? : @core.Fragment,
) -> Int32 {
  self.next_paste_choice += 1
  let token = self.next_paste_choice
  self.paste_choice = Some({
    token,
    plain,
    markdown,
    selection: self.state.snapshot().selection,
    original_bounds,
  })
  token
}

///|
/// Undo the default interpretation and replace the original selection. The
/// new paste becomes the only undo item for this clipboard edit.
pub fn Session::choose_paste(
  self : Session,
  token : Int32,
  kind : String,
) -> Bool {
  guard self.paste_choice_valid(token) && self.paste_choice is Some(choice) else {
    return false
  }
  let command : @core.Command = match kind {
    "plain" if choice.plain is Some(text) => PastePlainText(text)
    "markdown" if choice.markdown is Some(fragment) => PasteFragment(fragment)
    _ => return false
  }
  self.paste_choice = None
  self.dispatch(Undo)
  let (start, end) = choice.original_bounds
  self.dispatch(Select(start, end))
  if self.state.apply(command).operations().is_empty() {
    self.dispatch(Redo)
    return false
  }
  self.dispatch(command)
  true
}

///|
pub fn Session::paste_choice_valid(self : Session, token : Int32) -> Bool {
  self.paste_choice is Some(choice) &&
  choice.token == token &&
  !self.disposed &&
  !self.state.is_read_only() &&
  !self.state.is_composing() &&
  self.store.can_undo() &&
  self.state.snapshot().selection == choice.selection
}

///|
pub fn Session::cancel_paste_choice(self : Session, token : Int32) -> Unit {
  if self.paste_choice is Some(choice) && choice.token == token {
    self.paste_choice = None
  }
}

///|
pub fn Session::diff(self : Session, vector : Bytes) -> Result[Bytes, String] {
  self.store.diff(vector)
}

///|
/// Encode against a disposable replica so deleted payloads retained for local
/// undo do not count toward a large outbound update's size.
pub fn Session::compact_diff(
  self : Session,
  vector : Bytes,
) -> Result[Bytes, String] {
  let doc = @yrs.Doc(client_id=0UL, skip_gc=false, cleanup_formatting=false)
  defer doc.destroy()
  try {
    let remote = @yrs.StateVector::decode_v1(vector)
    doc.apply_update_v1(self.export_update())
    Ok(doc.encode_diff_v1(remote))
  } catch {
    _ => Err("Invalid collaborative update.")
  }
}

///|
/// Release retained undo/redo items without changing the shared document.
/// Composition must finish first so one IME commit remains an atomic undo unit.
pub fn Session::clear_history(self : Session) -> Result[Unit, String] {
  if self.disposed {
    return Err("Editor session has been disposed.")
  }
  if self.state.is_composing() {
    return Err("Finish composition before clearing history.")
  }
  self.paste_choice = None
  self.store.clear_history()
  self.typing = None
  self.publish()
  Ok(())
}

///|
pub fn Session::destroy(self : Session) -> Unit {
  if self.disposed {
    return
  }
  self.disposed = true
  self.paste_choice = None
  self.peers.clear()
  self.listeners.clear()
  self.pending.clear()
  self.store.destroy()
}

///|
pub extend View with Eq::{equal, not_equal}

///|
/// Missing causal dependencies must not be acknowledged as durably integrated.
pub fn Session::has_pending_updates(self : Session) -> Bool {
  self.store.doc.has_pending_updates() || self.store.doc.has_missing_updates()
}

///|
/// A local UI action may issue several domain commands as one undo unit.
/// Transport updates still preserve every original CRDT operation/identity.
pub fn Session::dispatch_group(
  self : Session,
  commands : Array[@core.Command],
) -> Unit {
  if self.disposed || self.state.is_read_only() || self.state.is_composing() {
    return
  }
  if commands.any(command => {
      match command {
        Undo | Redo | BeginComposition | EndComposition | SetReadOnly(_) => true
        _ => false
      }
    }) {
    return
  }
  self.store.break_undo_group()
  self.grouping = true
  for command in commands {
    self.dispatch(command)
  }
  self.grouping = false
  self.store.break_undo_group()
}
