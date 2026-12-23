///|
/// Mutable provider owns transport state; the Rabbita value is a small view.
#derive(Eq)
struct LiveView {
  connection : String
  dirty : Bool
  editing : Bool
  busy : Bool
  error : String
  revision : Int32
  updated_at : String
  members : Array[@sync.Member]
  contributors : DocumentContributors
  local_status : String
}

///|
let body_save_delay_ms = 500.0

///|
let body_checkpoint_idle_ms = 300.0

///|
let body_checkpoint_max_delay_ms = 1000.0

///|
let body_baseline_idle_ms = 2000.0

///|
#external
priv type Socket

///|
struct LiveProvider {
  session : @collab.Session
  key : String
  path : String
  mut view : LiveView
  mut socket : Socket?
  mut epoch : Int32
  mut alive : Bool
  mut importing : Bool
  mut generation : Int32
  mut acknowledged : Int32
  mut sent_generation : Int32
  mut sequence : Int32
  mut pending_sequence : Int32
  mut vector : Bytes
  mut ready : Bool
  mut schema_confirmed : Bool
  mut needs_send : Bool
  mut last_edit_at : Double
  mut read_only : Bool
  mut last_received : Double
  mut last_ping : Double
  mut retry_at : Double
  mut retries : Int32
  incoming : Array[@sync.Packet]
  mut incoming_size : Int32
  mut incoming_presence : @sync.Packet?
  mut incoming_presence_size : Int32
  mut self_id : Int32
  mut contributors_version : Int32
  mut contributors_loading : Bool
  mut contributors_retry_at : Double
  mut last_presence : @sync.Cursor?
  mut presence_at : Double
  mut notify : () -> Unit
  mut owner : String
  mut draft_key : String
  mut recovered : Array[LocalRecord]
  mut draft_packets : Array[Bytes]
  mut draft_cursor : Int32
  mut draft_busy : Bool
  mut checkpoint_deadline : Double?
  mut local_generation : Int32
  mut local_error : Bool
  mut recovery_error : Bool
  mut checkpoint_at : Double
  mut baseline_busy : Bool
  mut baseline_pending : Bool
  mut baseline_at : Double
}

///|
fn LiveProvider::new(
  session : @collab.Session,
  key : String,
  id : String,
  initial : StoredState,
) -> LiveProvider {
  {
    session,
    key,
    path: "/api/documents/\{encoded(id)}",
    view: {
      connection: "connecting",
      dirty: false,
      editing: false,
      busy: false,
      error: "",
      revision: initial.revision,
      updated_at: initial.updated_at,
      members: [],
      contributors: { version: 0, people: [], },
      local_status: "ready",
    },
    socket: None,
    epoch: 0,
    alive: false,
    importing: false,
    generation: 0,
    acknowledged: 0,
    sent_generation: 0,
    sequence: 0,
    pending_sequence: 0,
    vector: b"",
    ready: false,
    schema_confirmed: false,
    needs_send: false,
    last_edit_at: 0.0,
    read_only: false,
    last_received: 0.0,
    last_ping: 0.0,
    retry_at: 0.0,
    retries: 0,
    incoming: [],
    incoming_size: 0,
    incoming_presence: None,
    incoming_presence_size: 0,
    self_id: 0,
    contributors_version: 0,
    contributors_loading: false,
    contributors_retry_at: 0.0,
    last_presence: None,
    presence_at: 0.0,
    notify: () => (),
    owner: "",
    draft_key: "",
    recovered: [],
    draft_packets: [],
    draft_cursor: 0,
    draft_busy: false,
    checkpoint_deadline: None,
    local_generation: 0,
    local_error: false,
    recovery_error: false,
    checkpoint_at: 0.0,
    baseline_busy: false,
    baseline_pending: false,
    baseline_at: 0.0,
  }
}

///|
fn LiveProvider::publish(self : LiveProvider) -> Unit {
  let dirty = self.generation != self.acknowledged
  self.view = {
    ..self.view,
    dirty,
    editing: dirty &&
    self.generation != self.sent_generation &&
    clock_ms() - self.last_edit_at < body_save_delay_ms,
    busy: self.pending_sequence != 0,
    local_status: if self.local_error || self.recovery_error {
      "error"
    } else if dirty && self.local_generation < self.generation {
      "saving"
    } else if dirty {
      "saved"
    } else {
      "ready"
    },
  }
  set_unsaved(self.key, dirty)
  (self.notify)()
}

///|
fn LiveProvider::disconnect(self : LiveProvider, error~ : String = "") -> Unit {
  self.epoch += 1
  if self.socket is Some(socket) {
    socket_close(socket)
  }
  self.socket = None
  self.self_id = 0
  self.last_presence = None
  self.session.set_remote_selections([])
  self.ready = false
  self.schema_confirmed = false
  self.pending_sequence = 0
  self.incoming.clear()
  self.incoming_size = 0
  self.incoming_presence = None
  self.incoming_presence_size = 0
  self.retries += 1
  let delay = (500 * (1 << self.retries.min(5))).min(10000)
  self.retry_at = clock_ms() + delay.to_double()
  self.view = { ..self.view, connection: "offline", error, members: [], }
  self.publish()
}

///|
fn LiveProvider::send(self : LiveProvider, packet : @sync.Packet) -> Bool {
  guard self.socket is Some(socket) else { return false }
  let bytes = @sync.encode(packet)
  if bytes.length() > @sync.max_packet {
    self.disconnect(error="save.tooLarge")
    return false
  }
  if !socket_send(socket, bytes) {
    self.disconnect()
    return false
  }
  true
}

///|
fn LiveProvider::connect(self : LiveProvider) -> Unit {
  if !self.alive || (!self.owner.is_empty() && local_user_id() != self.owner) {
    return
  }
  self.epoch += 1
  let epoch = self.epoch
  self.sequence = 0
  self.view = { ..self.view, connection: "connecting", error: "", }
  self.last_received = clock_ms()
  let path = self.path + "/sync"
  self.socket = Some(
    socket_open(
      if self.owner.is_empty() {
        path
      } else {
        path + "?owner=" + encoded(self.owner)
      },
      (kind, bytes, code, reason) => {
        if !self.alive || self.epoch != epoch {
          return
        }
        match kind {
          "open" =>
            self.send(
              @sync.packet(
                Hello,
                updated_at=@sync.attachment_capabilities,
                vector=self.session.state_vector(),
              ),
            )
            |> ignore
          "message" => {
            self.last_received = clock_ms()
            match @sync.decode(bytes) {
              Err(_) => self.disconnect(error="save.invalid")
              Ok(packet) =>
                if self.enqueue_incoming(packet, bytes.length()) {
                  self.drain()
                } else {
                  self.disconnect()
                }
            }
          }
          "close" => {
            let error = if code == 1008 {
              "save.access"
            } else if code == 1009 || reason == "too-large" {
              "save.tooLarge"
            } else if code == 1007 || code == 1002 {
              "save.invalid"
            } else {
              ""
            }
            self.disconnect(error~)
          }
          _ => self.disconnect()
        }
      },
    ),
  )
  self.publish()
}

///|
fn LiveProvider::drain(self : LiveProvider) -> Unit {
  // Defer both data and acknowledgments so IME never receives an unrelated edit
  // and preedit never becomes a durable outbound update.
  if self.session.view().composing {
    return
  }
  let packets = self.incoming.copy()
  // Full presence snapshots replace each other while IME owns the buffer.
  // Import all causal content first, then resolve only the latest roster.
  if self.incoming_presence is Some(presence) {
    packets.push(presence)
  }
  self.incoming.clear()
  self.incoming_size = 0
  self.incoming_presence = None
  self.incoming_presence_size = 0
  for packet in packets {
    match packet.kind {
      Hello => {
        if self.schema_confirmed ||
          packet.updated_at != @sync.attachment_capabilities ||
          packet.sequence != 0 ||
          packet.revision != 0 ||
          !packet.vector.is_empty() ||
          !packet.update.is_empty() {
          self.disconnect(error="save.invalid")
          return
        }
        self.schema_confirmed = true
      }
      Sync | Ack | Broadcast => {
        // A cached new page must not write list/order metadata to a server
        // that cannot persist its schema or protect legacy readers.
        if !self.schema_confirmed ||
          packet.revision < 1 ||
          packet.vector.is_empty() {
          self.disconnect(error="save.invalid")
          return
        }
        self.importing = true
        let imported = self.session.receive(packet.update)
        self.importing = false
        if imported is Err(_) || self.session.has_pending_updates() {
          self.disconnect(error="save.invalid")
          return
        }
        // Server-to-client order is guaranteed by one bounded queue per socket.
        // An ack for our submitted generation alone can clear local dirty work.
        if packet.revision >= self.view.revision {
          if packet.revision > self.view.revision && !self.read_only {
            self.baseline_pending = true
          }
          self.vector = packet.vector
          self.view = {
            ..self.view,
            revision: packet.revision,
            updated_at: packet.updated_at,
          }
        }
        if packet.kind == Sync {
          self.ready = true
          self.retries = 0
          self.needs_send = !self.read_only
          self.view = {
            ..self.view,
            connection: if self.read_only {
              "connected"
            } else {
              "syncing"
            },
          }
        } else if packet.kind == Ack {
          if packet.sequence != self.pending_sequence ||
            self.pending_sequence == 0 {
            self.disconnect(error="save.invalid")
            return
          }
          self.acknowledged = self.sent_generation
          self.pending_sequence = 0
          self.view = { ..self.view, connection: "connected", error: "", }
          if self.acknowledged == self.generation {
            self.checkpoint_deadline = None
            self.clear_drafts()
          }
        }
      }
      Presence =>
        match @sync.decode_roster(packet.update) {
          Err(_) => {
            self.disconnect(error="save.invalid")
            return
          }
          Ok(roster) => {
            self.self_id = roster.self_id
            if roster.contributors_version is Some(version) {
              self.contributors_version = self.contributors_version.max(version)
            }
            self.view = { ..self.view, members: roster.members, }
            let peers : Array[@collab.RemoteSelection] = []
            for entry in roster.members {
              if entry.peer_id != self.self_id &&
                !entry.cursor.anchor.is_empty() {
                peers.push({
                  id: entry.peer_id,
                  name: entry.name,
                  color: entry.color,
                  anchor: @base64.decode(entry.cursor.anchor),
                  focus: @base64.decode(entry.cursor.focus),
                }) catch {
                  _ => ()
                }
              }
            }
            self.session.set_remote_selections(peers)
          }
        }
      Pong => ()
      _ => {
        self.disconnect(error="save.invalid")
        return
      }
    }
  }
  self.publish()
}

///|
fn LiveProvider::flush(self : LiveProvider) -> Unit {
  if self.read_only ||
    !self.ready ||
    self.pending_sequence != 0 ||
    self.session.view().composing {
    return
  }
  if !self.needs_send && self.generation == self.acknowledged {
    return
  }
  // An explicit save can send before the normal local checkpoint is due.
  if self.checkpoint_deadline is Some(_) {
    self.checkpoint()
  }
  let update = match self.session.diff(self.vector) {
    Ok(update) if update.length() > @sync.max_document_bytes =>
      self.session.compact_diff(self.vector)
    result => result
  }
  let update = match update {
    Ok(update) => update
    Err(_) => {
      self.disconnect(error="save.invalid")
      return
    }
  }
  self.sequence += 1
  self.pending_sequence = self.sequence
  self.sent_generation = self.generation
  self.needs_send = false
  self.send(
    @sync.packet(
      Update,
      sequence=self.sequence,
      vector=self.session.state_vector(),
      update~,
    ),
  )
  |> ignore
  self.publish()
}

///|
fn LiveProvider::tick(self : LiveProvider) -> Unit {
  if !self.alive {
    return
  }
  let now = clock_ms()
  if !self.owner.is_empty() && local_user_id() != self.owner {
    if self.socket is Some(_) {
      self.disconnect(error="save.account")
    }
    return
  }
  if self.checkpoint_due(now) {
    self.checkpoint()
  }
  if self.socket is None {
    if self.view.error.is_empty() && now >= self.retry_at {
      self.connect()
    }
    return
  }
  if now - self.last_received > 15000.0 {
    self.disconnect()
    return
  }
  self.drain()
  if self.baseline_pending && self.ready {
    self.clear_drafts()
  }
  if self.generation == self.acknowledged ||
    now - self.last_edit_at >= body_save_delay_ms {
    self.flush()
    if self.view.editing {
      self.publish()
    }
  }
  self.flush_presence(now)
  if self.ready && now - self.last_ping >= 5000.0 {
    self.last_ping = now
    self.send(@sync.packet(Ping)) |> ignore
  }
}

///|
fn LiveProvider::retry(self : LiveProvider) -> Unit {
  self.disconnect()
  self.retry_at = 0.0
  self.connect()
}

///|
fn LiveProvider::start(self : LiveProvider, notify : () -> Unit) -> Unit {
  self.alive = true
  self.notify = notify
  set_unsaved(self.key, self.generation != self.acknowledged)
  self.session.observe_updates(self.key, update => {
    if !self.draft_key.is_empty() && !self.read_only {
      // Remote packets also close causal gaps in an older cached baseline.
      self.draft_packets.push(update)
    }
    if self.importing {
      return
    }
    self.generation += 1
    self.last_edit_at = clock_ms()
    // Remember the first edit in the batch without encoding in the input task.
    if self.checkpoint_deadline is None {
      self.checkpoint_deadline = Some(
        self.last_edit_at + body_checkpoint_max_delay_ms,
      )
    }
    self.publish()
  })
  self.connect()
  if self.generation != self.acknowledged {
    self.checkpoint_deadline = Some(clock_ms() + body_checkpoint_max_delay_ms)
  }
}

///|
fn LiveProvider::destroy(self : LiveProvider) -> Unit {
  // Persist committed packets before releasing yrs; preedit remains in memory.
  self.checkpoint()
  self.alive = false
  self.epoch += 1
  if self.socket is Some(socket) {
    socket_close(socket)
  }
  self.socket = None
  self.session.unobserve_updates(self.key)
  self.session.set_remote_selections([])
  self.incoming.clear()
  self.incoming_presence = None
  self.incoming_presence_size = 0
  self.incoming_size = 0
  remove_unsaved(self.key)
  self.session.destroy()
  self.notify = () => ()
}

///|
fn LiveProvider::checkpoint_due(self : LiveProvider, now : Double) -> Bool {
  (self.generation != self.acknowledged || self.baseline_pending) &&
  self.local_generation < self.generation &&
  !self.draft_busy &&
  (match self.checkpoint_deadline {
    Some(deadline) =>
      now >= deadline || now - self.last_edit_at >= body_checkpoint_idle_ms
    None => now - self.checkpoint_at >= body_checkpoint_max_delay_ms
  })
}

///|
fn LiveProvider::discard_cached_packets(
  self : LiveProvider,
  through : Int32,
) -> Unit {
  if through > self.draft_cursor {
    let count = through - self.draft_cursor
    self.draft_packets = self.draft_packets[count:].to_owned()
    self.draft_cursor = through
  }
}

///|
fn LiveProvider::checkpoint(self : LiveProvider) -> Unit {
  if self.draft_key.is_empty() ||
    self.draft_busy ||
    self.local_generation >= self.generation ||
    (self.alive && self.session.view().composing) {
    return
  }
  self.checkpoint_deadline = None
  self.checkpoint_at = clock_ms()
  let generation = self.generation
  let through = self.draft_cursor + self.draft_packets.length()
  let records : Array[LocalRecord] = []
  let batch : Array[Bytes] = []
  let mut size = 0
  let mut start = self.draft_cursor
  for index, bytes in self.draft_packets {
    let encoded_size = (bytes.length() + 2) / 3 * 4
    if encoded_size > 2796204 {
      self.local_error = true
      self.publish()
      return
    }
    if size + encoded_size > 2796204 {
      records.push({
        key: self.draft_key + ":" + start.to_string(),
        value: body_updates_value(batch),
      })
      batch.clear()
      start = self.draft_cursor + index
      size = 0
    }
    batch.push(bytes)
    size += encoded_size
  }
  if !batch.is_empty() {
    records.push({
      key: self.draft_key + ":" + start.to_string(),
      value: body_updates_value(batch),
    })
  }
  if records.is_empty() {
    return
  }
  self.draft_busy = true
  local_write(
    "put-records",
    self.draft_key,
    @json.to_json(records).stringify(),
    ok => {
      self.draft_busy = false
      if ok {
        self.discard_cached_packets(through)
        self.local_generation = generation
        self.recovered.append(records)
      }
      self.local_error = !ok
      if self.alive {
        if ok && self.acknowledged == self.generation {
          self.clear_drafts()
        }
        self.publish()
      } else if ok {
        self.checkpoint()
      }
    },
  )
}

///|
fn LiveProvider::clear_drafts(self : LiveProvider) -> Unit {
  if self.read_only ||
    self.draft_key.is_empty() ||
    (
      !self.baseline_pending &&
      self.recovered.is_empty() &&
      self.draft_packets.is_empty()
    ) {
    return
  }
  self.baseline_pending = true
  let now = clock_ms()
  if self.baseline_busy ||
    self.draft_busy ||
    self.session.view().composing ||
    self.acknowledged != self.generation ||
    now - self.last_edit_at < body_baseline_idle_ms ||
    now - self.baseline_at < body_baseline_idle_ms {
    return
  }
  self.baseline_pending = false
  self.baseline_busy = true
  let generation = self.generation
  let revision = self.view.revision
  let through = self.draft_cursor + self.draft_packets.length()
  let records = self.recovered.copy()
  self.baseline_at = now
  // Fetch the server's already encoded revision. An offline cache write only
  // retires journal rows covered by that revision.
  refresh_baseline(self.owner, self.path, revision, records, ok => {
    self.baseline_busy = false
    if ok {
      self.local_generation = self.local_generation.max(generation)
      self.discard_cached_packets(through)
      let removed = Set::from_array(records.map(record => record.key))
      self.recovered = self.recovered.filter(record => {
        !removed.contains(record.key)
      })
    } else {
      self.baseline_pending = true
    }
    if self.alive && generation == self.generation {
      self.local_error = !ok
      self.publish()
    }
  })
}

///|
extern "js" fn socket_open(
  path : String,
  callback : (String, Bytes, Int32, String) -> Unit,
) -> Socket =
  #|(path, callback) => {
  #|  const socket = new WebSocket(new URL(path, location.href).href.replace(/^http/, 'ws'));
  #|  socket.binaryType = 'arraybuffer';
  #|  socket.onopen = () => callback('open', new Uint8Array(), 0, '');
  #|  socket.onmessage = event => {
  #|    if (!(event.data instanceof ArrayBuffer) || event.data.byteLength > 2163000) { socket.close(1009, 'too-large'); return; }
  #|    callback('message', new Uint8Array(event.data), 0, '');
  #|  };
  #|  socket.onclose = event => callback('close', new Uint8Array(), event.code, event.reason);
  #|  socket.onerror = () => {};
  #|  return socket;
  #|}

///|
extern "js" fn socket_send(socket : Socket, bytes : Bytes) -> Bool =
  #|(socket, bytes) => { if (socket.readyState !== WebSocket.OPEN || socket.bufferedAmount + bytes.byteLength > 4326000) return false; try { socket.send(bytes); return true; } catch { return false; } }

///|
extern "js" fn socket_close(socket : Socket) -> Unit =
  #|(socket) => { socket.onopen = socket.onmessage = socket.onclose = socket.onerror = null; socket.close(); }

///|
fn LiveProvider::flush_presence(self : LiveProvider, now : Double) -> Unit {
  if !self.ready ||
    self.self_id == 0 ||
    self.pending_sequence != 0 ||
    self.session.view().composing ||
    self.generation != self.acknowledged ||
    now - self.presence_at < 150.0 {
    return
  }
  let cursor : @sync.Cursor = if self.session.is_focused() {
    let (anchor, focus) = self.session.selection_anchors()
    { anchor: @base64.encode(anchor[:]), focus: @base64.encode(focus[:]), }
  } else {
    { anchor: "", focus: "", }
  }
  if self.last_presence == Some(cursor) {
    return
  }
  self.presence_at = now
  if self.send(@sync.packet(Awareness, update=@sync.encode_cursor(cursor))) {
    self.last_presence = Some(cursor)
  }
}

///|
fn LiveProvider::enqueue_incoming(
  self : LiveProvider,
  packet : @sync.Packet,
  size : Int32,
) -> Bool {
  match packet.kind {
    // Receipt already updates last_received; heartbeats need no deferred work.
    Pong => true
    Presence => {
      let pending_size = self.incoming_size - self.incoming_presence_size + size
      if pending_size > 4326000 {
        return false
      }
      self.incoming_presence = Some(packet)
      self.incoming_presence_size = size
      self.incoming_size = pending_size
      true
    }
    _ => {
      if self.incoming.length() >= 64 || self.incoming_size + size > 4326000 {
        return false
      }
      self.incoming.push(packet)
      self.incoming_size += size
      true
    }
  }
}
