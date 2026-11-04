///|
/// Rooms own connections, not a second mutable CRDT authority. Every accepted
/// update is merged and committed through Store before broadcasting or acking.
struct Rooms {
  rooms : Map[String, Room]
  mut next_peer : Int32
}

///|
struct Room {
  peers : Map[Int32, Peer]
  mut vector : Bytes
  mut revision : Int32
}

///|
struct Peer {
  id : Int32
  token : String
  queue : @aqueue.Queue[Outbound]
  socket : @websocket.Conn
  mut queued_bytes : Int32
  mut ready : Bool
  mut closed : Bool
}

///|
enum Outbound {
  Data(Bytes)
  Denied
}

///|
fn Rooms::new() -> Rooms {
  { rooms: Map([]), next_peer: 0, }
}

///|
fn state_session(content : @store.DocumentState) -> @collab.Session raise {
  match
    @collab.Session::join(
      client_id=server_client_id(),
      @base64.decode(content.state),
    ) {
    Ok(session) => session
    Err(_) => fail("Invalid durable document")
  }
}

///|
fn server_client_id() -> UInt64 {
  guard @env.rand(6) is Some(bytes) else {
    abort("secure randomness unavailable")
  }
  let mut id = 0UL
  for byte in bytes {
    id = id * 256UL + byte.to_uint64()
  }
  id + 1UL
}

///|
fn Peer::stop(self : Peer) -> Unit {
  self.closed = true
  self.queue.close(clear=true)
  self.socket.close()
}

///|
fn Peer::enqueue(self : Peer, packet : @sync.Packet) -> Unit {
  if self.closed {
    return
  }
  let bytes = @sync.encode(packet)
  // Slow readers reconnect and recover from durable state, never silently miss
  // packets. The single writer below avoids overlapping WebSocket sends.
  if self.queued_bytes + bytes.length() > 4326000 ||
    !(self.queue.try_put(Data(bytes)) catch { _ => false }) {
    self.stop()
    return
  }
  self.queued_bytes += bytes.length()
}

///|
fn Peer::deny(self : Peer) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  if !(self.queue.try_put(Denied) catch { _ => false }) {
    self.stop()
  }
}

///|
fn authorized(
  db : @store.Store,
  peer : Peer,
  id : String,
) -> @store.User? raise {
  guard db.current_user(peer.token) is Some(user) &&
    db.document_metadata(user, id) is Some(_) else {
    return None
  }
  Some(user)
}

///|
fn Rooms::publish(
  self : Rooms,
  db : @store.Store,
  id : String,
  content : @store.DocumentState,
  except~ : Int32 = -1,
) -> Unit raise {
  guard self.rooms.get(id) is Some(room) && content.revision > room.revision else {
    return
  }
  let session = state_session(content)
  defer session.destroy()
  let delta = session.diff(room.vector).unwrap()
  room.vector = session.state_vector()
  room.revision = content.revision
  for _, peer in room.peers.copy() {
    if authorized(db, peer, id) is None {
      peer.deny()
    } else if peer.ready && peer.id != except {
      peer.enqueue(
        @sync.packet(
          Broadcast,
          revision=content.revision,
          updated_at=content.updated_at,
          vector=room.vector,
          update=delta,
        ),
      )
    }
  }
}

///|
async fn Rooms::serve(
  self : Rooms,
  db : @store.Store,
  req : @moonback.Request,
  res : @moonback.Responder,
  origin : String,
) -> Unit {
  // Browser cookies alone are not a cross-origin WebSocket authorization rule.
  guard req.headers.get("Origin") == Some(origin) else {
    res.send_json(
      { "message": "Invalid WebSocket origin." },
      status=403,
      headers=private_headers(),
    )
    return
  }
  let token = req.cookie().get("ourdocs_session").unwrap_or("")
  guard db.current_user(token) is Some(user) else {
    res.send_json(
      { "message": "Sign in to continue." },
      status=401,
      headers=private_headers(),
    )
    return
  }
  let id = req.params["id"].to_owned()
  guard db.document_state(user, id) is Some(initial) else {
    res.send_json(
      { "message": "Document not found or access denied." },
      status=404,
      headers=private_headers(),
    )
    return
  }
  let count = self.rooms
    .values()
    .fold(init=0, (count, room) => count + room.peers.length())
  if count >= 1024 ||
    self.rooms.get(id).map(room => room.peers.length() >= 64).unwrap_or(false) {
    res.send_json(
      { "message": "Collaboration room is full." },
      status=429,
      headers=private_headers(),
    )
    return
  }
  let socket = res.upgrade(req)
  defer socket.close()
  // Never escape to HTTP error middleware after the connection was upgraded.
  try {
    let initial_session = state_session(initial)
    let initial_vector = initial_session.state_vector()
    initial_session.destroy()
    if !self.rooms.contains(id) {
      self.rooms[id] = {
        peers: Map([]),
        vector: initial_vector,
        revision: initial.revision,
      }
    }
    let room = self.rooms[id]
    self.next_peer += 1
    let peer : Peer = {
      id: self.next_peer,
      token,
      queue: @aqueue.Queue(kind=Blocking(64)),
      socket,
      queued_bytes: 0,
      ready: false,
      closed: false,
    }
    room.peers[peer.id] = peer
    defer {
      room.peers.remove(peer.id) |> ignore
      peer.stop()
      if room.peers.is_empty() {
        self.rooms.remove(id) |> ignore
      }
    }
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        while true {
          match peer.queue.get() {
            Data(bytes) => {
              peer.queued_bytes -= bytes.length()
              if authorized(db, peer, id) is None {
                @async.with_timeout(1000, () => {
                  socket.send_close(code=PolicyViolation, reason="access")
                })
                peer.stop()
                return
              }
              @async.with_timeout(10000, () => socket.send_binary(bytes[:]))
            }
            Denied => {
              @async.with_timeout(1000, () => {
                socket.send_close(code=PolicyViolation, reason="access")
              })
              peer.stop()
              return
            }
          }
        }
      })
      group.spawn_bg(() => {
        while true {
          @async.sleep(5000)
          if authorized(db, peer, id) is None {
            peer.deny()
            return
          }
        }
      })
      let mut last_sequence = 0
      let mut hello = false
      while !peer.closed {
        let message = @async.with_timeout(45000, () => socket.recv())
        guard message.kind is Binary else {
          socket.send_close(code=UnsupportedData, reason="binary-required")
          break
        }
        let buffer = @buffer.Buffer()
        while message.read_some(max_len=65536) is Some(chunk) {
          if buffer.length() + chunk.length() > @sync.max_packet {
            socket.send_close(code=MessageTooBig, reason="too-large")
            peer.stop()
            return
          }
          buffer.write_bytes(chunk[:])
        }
        guard authorized(db, peer, id) is Some(user) else {
          socket.send_close(code=PolicyViolation, reason="access")
          break
        }
        let packet = match @sync.decode(buffer.to_bytes()) {
          Ok(packet) => packet
          Err(_) => {
            socket.send_close(code=ProtocolError, reason="invalid-packet")
            break
          }
        }
        match packet.kind {
          Hello if !hello && packet.update.is_empty() => {
            let content = db.document_state(user, id).unwrap()
            let session = state_session(content)
            defer session.destroy()
            let delta = match session.diff(packet.vector) {
              Ok(delta) => delta
              Err(_) => {
                socket.send_close(
                  code=InvalidFramePayload,
                  reason="invalid-vector",
                )
                break
              }
            }
            hello = true
            peer.enqueue(
              @sync.packet(
                Sync,
                revision=content.revision,
                updated_at=content.updated_at,
                vector=session.state_vector(),
                update=delta,
              ),
            )
            // The initial sync must precede deltas that depend on its state.
            peer.ready = true
          }
          Update if hello && packet.sequence == last_sequence + 1 => {
            let current = state_session(db.document_state(user, id).unwrap())
            let valid_vector = current.diff(packet.vector) is Ok(_)
            current.destroy()
            if !valid_vector {
              socket.send_close(
                code=InvalidFramePayload,
                reason="invalid-vector",
              )
              break
            }
            last_sequence = packet.sequence
            // Capture the server diff against the sender's known state; include
            // deletions even when the insertion state vector has not advanced.
            match db.apply_document_update(user, id, packet.update) {
              Saved(content) => {
                let session = state_session(content)
                defer session.destroy()
                let delta = match session.diff(packet.vector) {
                  Ok(delta) => delta
                  Err(_) => {
                    socket.send_close(
                      code=InvalidFramePayload,
                      reason="invalid-vector",
                    )
                    break
                  }
                }
                self.publish(db, id, content, except=peer.id)
                peer.enqueue(
                  @sync.packet(
                    Ack,
                    sequence=packet.sequence,
                    revision=content.revision,
                    updated_at=content.updated_at,
                    vector=session.state_vector(),
                    update=delta,
                  ),
                )
              }
              TooLarge => {
                socket.send_close(code=MessageTooBig, reason="too-large")
                break
              }
              Missing => {
                socket.send_close(code=PolicyViolation, reason="access")
                break
              }
              _ => {
                socket.send_close(
                  code=InvalidFramePayload,
                  reason="invalid-update",
                )
                break
              }
            }
          }
          Ping if hello && packet.update.is_empty() =>
            peer.enqueue(@sync.packet(Pong))
          _ => {
            socket.send_close(code=ProtocolError, reason="unexpected-message")
            break
          }
        }
      }
      // Cancel the queue writer/heartbeat as soon as the reader exits.
      group.return_immediately(())
    })
  } catch {
    _ => ()
  }
}
