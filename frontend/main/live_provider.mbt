///|
/// Mutable provider owns transport state; the Rabbita value is a small view.
#derive(Eq)
struct LiveView {
  connection : String
  dirty : Bool
  busy : Bool
  error : String
  revision : Int32
  updated_at : String
}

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
  mut needs_send : Bool
  mut last_received : Double
  mut last_ping : Double
  mut retry_at : Double
  mut retries : Int32
  incoming : Array[@sync.Packet]
  mut incoming_size : Int32
  mut notify : () -> Unit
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
    path: "/api/documents/\{encoded(id)}/sync",
    view: {
      connection: "connecting",
      dirty: false,
      busy: false,
      error: "",
      revision: initial.revision,
      updated_at: initial.updated_at,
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
    needs_send: false,
    last_received: 0.0,
    last_ping: 0.0,
    retry_at: 0.0,
    retries: 0,
    incoming: [],
    incoming_size: 0,
    notify: () => (),
  }
}

///|
fn LiveProvider::publish(self : LiveProvider) -> Unit {
  let dirty = self.generation != self.acknowledged
  self.view = { ..self.view, dirty, busy: self.pending_sequence != 0, }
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
  self.ready = false
  self.pending_sequence = 0
  self.incoming.clear()
  self.incoming_size = 0
  self.retries += 1
  let delay = (500 * (1 << self.retries.min(5))).min(10000)
  self.retry_at = clock_ms() + delay.to_double()
  self.view = { ..self.view, connection: "offline", error, }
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
  if !self.alive {
    return
  }
  self.epoch += 1
  let epoch = self.epoch
  self.sequence = 0
  self.view = { ..self.view, connection: "connecting", error: "", }
  self.last_received = clock_ms()
  self.socket = Some(
    socket_open(self.path, (kind, bytes, code, reason) => {
      if !self.alive || self.epoch != epoch {
        return
      }
      match kind {
        "open" =>
          self.send(@sync.packet(Hello, vector=self.session.state_vector()))
          |> ignore
        "message" => {
          self.last_received = clock_ms()
          match @sync.decode(bytes) {
            Err(_) => self.disconnect(error="save.invalid")
            Ok(packet) =>
              if self.incoming_size + bytes.length() > 4326000 ||
                self.incoming.length() >= 64 {
                self.disconnect()
              } else {
                self.incoming.push(packet)
                self.incoming_size += bytes.length()
                self.drain()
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
    }),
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
  self.incoming.clear()
  self.incoming_size = 0
  for packet in packets {
    match packet.kind {
      Sync | Ack | Broadcast => {
        if packet.revision < 1 || packet.vector.is_empty() {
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
          self.needs_send = true
          self.view = { ..self.view, connection: "syncing", }
        } else if packet.kind == Ack {
          if packet.sequence != self.pending_sequence ||
            self.pending_sequence == 0 {
            self.disconnect(error="save.invalid")
            return
          }
          self.acknowledged = self.sent_generation
          self.pending_sequence = 0
          self.view = { ..self.view, connection: "connected", error: "", }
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
  if !self.ready || self.pending_sequence != 0 || self.session.view().composing {
    return
  }
  if !self.needs_send && self.generation == self.acknowledged {
    return
  }
  let update = match self.session.diff(self.vector) {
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
  self.flush()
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
  set_unsaved(self.key, false)
  self.session.observe_updates(self.key, _ => {
    if self.importing {
      return
    }
    self.generation += 1
    // Observe updates synchronously but export only after the yrs transaction.
    self.publish()
  })
  self.connect()
}

///|
fn LiveProvider::destroy(self : LiveProvider) -> Unit {
  self.alive = false
  self.epoch += 1
  if self.socket is Some(socket) {
    socket_close(socket)
  }
  self.socket = None
  self.session.unobserve_updates(self.key)
  self.incoming.clear()
  remove_unsaved(self.key)
  self.session.destroy()
  self.notify = () => ()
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
