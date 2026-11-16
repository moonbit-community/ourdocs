///|
/// Local UI state. No shared handles escape into the domain document or view.
#derive(Eq)
pub(all) struct View {
  snapshot : @core.Snapshot
  read_only : Bool
  composing : Bool
  can_undo : Bool
  can_redo : Bool
  peers : Array[RemoteCursor]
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
  mut disposed : Bool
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
      } else if store.document().validate() is Some(error) {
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
    store.document(),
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
    disposed: false,
  }
}

///|
pub fn Session::view(self : Session) -> View {
  {
    snapshot: self.state.snapshot(),
    peers: self.remote_cursors(),
    read_only: self.state.is_read_only(),
    composing: self.state.is_composing(),
    can_undo: !self.state.is_read_only() &&
    !self.state.is_composing() &&
    self.store.can_undo(),
    can_redo: !self.state.is_read_only() &&
    !self.state.is_composing() &&
    self.store.can_redo(),
  }
}

///|
fn Session::publish(self : Session) -> Unit {
  for _, listener in self.listeners.copy() {
    listener()
  }
}

///|
pub fn Session::dispatch(self : Session, command : @core.Command) -> Unit {
  if self.disposed {
    return
  }
  if command == @core.BeginComposition {
    self.store.end_composition()
  }
  let previous = self.state.snapshot()
  let allowed = !self.state.is_read_only() && !self.state.is_composing()
  let next = match command {
    Undo if allowed => {
      let selection = self.store.undo(previous.selection)
      self.state.refresh(self.store.document(), selection).end_input_sequence()
    }
    Redo if allowed => {
      let selection = self.store.redo(previous.selection)
      self.state.refresh(self.store.document(), selection).end_input_sequence()
    }
    _ => {
      let mut next = self.state
      for step in self.state.input_steps(command) {
        self.store.commit(
          step.operations(),
          next.snapshot().selection,
          composing=self.state.is_composing() || self.grouping,
        )
        next = step.refresh(self.store.document(), step.snapshot().selection)
      }
      next
    }
  }
  self.state = next
  if command == EndComposition || command is SetReadOnly(_) {
    self.store.end_composition()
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
  match self.store.receive(update) {
    Err(error) => Err(error)
    Ok(_) => {
      self.state = self.state.refresh(
        self.store.document(),
        self.store.resolve(anchors),
      )
      self.publish()
      Ok(())
    }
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
pub fn Session::state_vector(self : Session) -> Bytes {
  self.store.state_vector()
}

///|
pub fn Session::diff(self : Session, vector : Bytes) -> Result[Bytes, String] {
  self.store.diff(vector)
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
  self.store.clear_history()
  self.publish()
  Ok(())
}

///|
pub fn Session::destroy(self : Session) -> Unit {
  if self.disposed {
    return
  }
  self.disposed = true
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
  self.store.end_composition()
  self.grouping = true
  for command in commands {
    self.dispatch(command)
  }
  self.grouping = false
  self.store.end_composition()
}
