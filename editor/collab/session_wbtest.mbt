///|
fn sample() -> @core.Document {
  {
    blocks: [
      @core.Block::paragraph("a", "Hello"),
      Quote("q", [
        Text("b", Heading(2), [{ text: "world", marks: [Bold], }]),
        @core.Block::paragraph("c", "last"),
      ]),
    ],
  }
}

///|
fn pair() -> (Session, Session) {
  let a = Session::new(client_id=1UL, initial=sample()).unwrap()
  let b = Session::join(client_id=2UL, a.export_update()).unwrap()
  (a, b)
}

///|
fn exchange(a : Session, b : Session) -> Unit raise {
  let left = a.export_update()
  let right = b.export_update()
  a.receive(right).unwrap()
  b.receive(left).unwrap()
  assert_eq(a.view().snapshot.document, b.view().snapshot.document)
  assert_eq(a.view().snapshot.document.validate(), None)
}

///|
test "compacted deltas merge concurrent edits and preserve local undo" {
  let (a, b) = pair()
  defer a.destroy()
  defer b.destroy()
  let vector = b.state_vector()
  let inserted = "retained".repeat(2048)
  a.dispatch(Replace(2, 2, inserted))
  a.dispatch(Replace(2, 2 + inserted.length(), ""))
  b.dispatch(Replace(4, 4, "REMOTE"))
  let compact = a.compact_diff(vector).unwrap()
  assert_true(compact.length() < a.diff(vector).unwrap().length())
  let concurrent = b.diff(vector).unwrap()
  b.receive(compact).unwrap()
  a.receive(concurrent).unwrap()
  assert_eq(b.state_vector(), a.state_vector())
  assert_eq(b.view().snapshot.document, a.view().snapshot.document)
  a.dispatch(Undo)
  b.receive(a.diff(b.state_vector()).unwrap()).unwrap()
  let restored = a.view().snapshot.document
  assert_true(restored.plain_text().contains(inserted))
  assert_true(restored.plain_text().contains("REMOTE"))
  assert_eq(b.view().snapshot.document, restored)
}

///|
test "domain projection and operations preserve split merge marks and quote paths" {
  let a = Session::new(client_id=1UL, initial=sample()).unwrap()
  assert_eq(a.view().snapshot.document, sample())
  a.dispatch(Select(8, 8))
  a.dispatch(Insert("\n"))
  assert_eq(a.view().snapshot.document.plain_text(), "Hello\nwo\nrld\nlast")
  assert_eq(a.view().snapshot.document.leaves()[2].runs[0].marks, [Bold])
  a.dispatch(Replace(8, 9, ""))
  assert_eq(a.view().snapshot.document, sample())
  a.dispatch(Select(3, 8))
  a.dispatch(Insert("!\nnew"))
  assert_eq(a.view().snapshot.document.plain_text(), "Hel!\nnewrld\nlast")
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, sample())
  a.dispatch(Redo)
  assert_eq(a.view().snapshot.document.plain_text(), "Hel!\nnewrld\nlast")
}

///|
test "concurrent text and marks converge while undo preserves remote input" {
  let (a, b) = pair()
  a.dispatch(Select(5, 5))
  a.dispatch(Insert(" A"))
  b.dispatch(Select(5, 5))
  b.dispatch(Insert(" B"))
  b.dispatch(Select(0, 5))
  b.dispatch(ToggleMark(Italic))
  exchange(a, b)
  assert_true(a.view().snapshot.document.plain_text().contains(" A"))
  assert_true(a.view().snapshot.document.plain_text().contains(" B"))
  a.dispatch(Undo)
  assert_false(a.view().snapshot.document.plain_text().contains(" A"))
  assert_true(a.view().snapshot.document.plain_text().contains(" B"))
  assert_true(
    a.view().snapshot.document.leaves()[0].runs[0].marks.contains(Italic),
  )
  exchange(a, b)
  a.dispatch(Redo)
  exchange(a, b)
  assert_true(a.view().snapshot.document.plain_text().contains(" A"))
}

///|
test "timed typing undoes a whole replacement and preserves remote edits" {
  let (a, b) = pair()
  defer a.destroy()
  defer b.destroy()
  let updates : Array[Bytes] = []
  a.observe_updates("test", packet => updates.push(packet))
  a.dispatch(Select(4, 1))
  let before = a.view().snapshot.selection
  a.dispatch(InputText(1, 4, "X"), typed_at=0.0)
  // Matching the caret after a text update must not end the group.
  a.dispatch(Select(2, 2))
  a.dispatch(InputText(2, 2, "\u{1F680}"), typed_at=220.0)
  assert_eq(updates.length(), 2)
  let after = a.view().snapshot.selection
  b.dispatch(Select(16, 16))
  b.dispatch(Insert("!"))
  exchange(a, b)
  assert_eq(
    a.view().snapshot.document.plain_text(),
    "HX\u{1F680}o\nworld\nlast!",
  )
  a.dispatch(Undo)
  exchange(a, b)
  assert_eq(a.view().snapshot.document.plain_text(), "Hello\nworld\nlast!")
  assert_eq(a.view().snapshot.selection, before)
  assert_false(a.view().can_undo)
  a.dispatch(Redo)
  exchange(a, b)
  assert_eq(
    a.view().snapshot.document.plain_text(),
    "HX\u{1F680}o\nworld\nlast!",
  )
  assert_eq(a.view().snapshot.selection, after)
}

///|
test "pauses, caret moves and other edits split timed typing history" {
  let a = Session::new(client_id=1UL, initial={
    blocks: [@core.Block::paragraph("a", "")],
  }).unwrap()
  defer a.destroy()
  a.dispatch(InputText(0, 0, "a"), typed_at=0.0)
  a.dispatch(InputText(1, 1, "b"), typed_at=200.0)
  a.dispatch(InputText(2, 2, "c"), typed_at=700.0)
  a.dispatch(InputText(3, 3, "d"), typed_at=760.0)
  a.dispatch(Select(1, 1))
  a.dispatch(Select(4, 4))
  a.dispatch(InputText(4, 4, "e"), typed_at=800.0)
  a.dispatch(PasteText("paste"))
  a.dispatch(InputText(10, 10, "f"), typed_at=810.0)
  assert_eq(a.view().snapshot.document.plain_text(), "abcdepastef")
  for expected in ["abcdepaste", "abcde", "abcd", "ab", ""] {
    a.dispatch(Undo)
    assert_eq(a.view().snapshot.document.plain_text(), expected)
  }
  assert_false(a.view().can_undo)
}

///|
test "concurrent split and input preserve the original text identity" {
  let (a, b) = pair()
  a.dispatch(Select(2, 2))
  a.dispatch(Insert("\n"))
  b.dispatch(Select(4, 4))
  b.dispatch(Insert("!"))
  exchange(a, b)
  assert_eq(a.view().snapshot.document.plain_text(), "He\nll!o\nworld\nlast")
  a.dispatch(Undo)
  exchange(a, b)
  assert_eq(a.view().snapshot.document.plain_text(), "Hell!o\nworld\nlast")
}

///|
test "concurrent merge and quote changes retain remote text with valid structure" {
  let (a, b) = pair()
  a.dispatch(Replace(5, 6, ""))
  b.dispatch(Select(9, 9))
  b.dispatch(Insert("!"))
  b.dispatch(ToggleQuote)
  exchange(a, b)
  assert_eq(a.view().snapshot.document.plain_text(), "Hellowor!ld\nlast")
  assert_eq(a.view().snapshot.document.validate(), None)
  a.dispatch(Undo)
  exchange(a, b)
  assert_eq(a.view().snapshot.document.plain_text(), "Hello\nwor!ld\nlast")
}

///|
test "relative selections survive remote insert delete and duplicate delivery" {
  let (a, b) = pair()
  a.dispatch(Select(4, 1))
  b.dispatch(Select(0, 0))
  b.dispatch(Insert("++"))
  a.receive(b.export_update()).unwrap()
  let selected = a.view().snapshot.selection
  assert_eq(selected.anchor, { block: "a", offset: 6, })
  assert_eq(selected.focus, { block: "a", offset: 3, })
  a.receive(b.export_update()).unwrap()
  assert_eq(a.view().snapshot.selection, selected)
  b.dispatch(Select(0, 9))
  b.dispatch(Insert(""))
  a.receive(b.export_update()).unwrap()
  assert_eq(a.view().snapshot.document.validate(), None)
  assert_true(
    a.view().snapshot.document
    .leaves()
    .any(leaf => leaf.id == a.view().snapshot.selection.focus.block),
  )
}

///|
test "composition queues remote updates and is one local undo unit" {
  let (a, b) = pair()
  a.dispatch(Select(0, 0))
  a.dispatch(BeginComposition)
  a.dispatch(Replace(0, 0, "n"))
  a.dispatch(Replace(0, 1, "ni"))
  b.dispatch(Select(5, 5))
  b.dispatch(Insert(" remote"))
  a.receive(b.export_update()).unwrap()
  assert_false(a.view().snapshot.document.plain_text().contains("remote"))
  a.dispatch(Replace(0, 2, "你"))
  a.dispatch(EndComposition)
  assert_eq(
    a.view().snapshot.document.plain_text(),
    "你Hello remote\nworld\nlast",
  )
  a.dispatch(Undo)
  assert_eq(
    a.view().snapshot.document.plain_text(),
    "Hello remote\nworld\nlast",
  )
  a.dispatch(Redo)
  assert_eq(
    a.view().snapshot.document.plain_text(),
    "你Hello remote\nworld\nlast",
  )
}

///|
test "quote normalization and readonly sessions remain independent" {
  let (a, b) = pair()
  a.dispatch(Select(0, 16))
  a.dispatch(ToggleQuote)
  b.dispatch(Select(7, 8))
  b.dispatch(ToggleQuote)
  exchange(a, b)
  let old = a.view().snapshot.document
  a.dispatch(SetReadOnly(true))
  a.dispatch(Insert("ignored"))
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, old)
  b.dispatch(Select(0, 0))
  b.dispatch(Insert("remote"))
  exchange(a, b)
  assert_true(a.view().snapshot.document.plain_text().has_prefix("remote"))
}

///|
test "replica join requires an existing document and rejects malformed state" {
  assert_true(
    Session::new(client_id=9007199254740992UL, initial=sample()) is Err(_),
  )
  assert_true(Session::join(client_id=3UL, b"invalid") is Err(_))
  let empty = @yrs.Doc(client_id=9UL)
  assert_true(
    Session::join(client_id=3UL, empty.encode_state_as_update_v1()) is Err(_),
  )
  let a = Session::new(client_id=1UL, initial=@core.Document::empty()).unwrap()
  let b = Session::join(client_id=2UL, a.export_update()).unwrap()
  b.dispatch(Insert("🚀"))
  exchange(a, b)
  assert_eq(a.view().snapshot.document.plain_text(), "🚀")
  b.dispatch(Backspace)
  exchange(a, b)
  assert_eq(a.view().snapshot.document, @core.Document::empty())
}

///|
test "incremental packets tolerate reversal duplication and state vector recovery" {
  let (a, b) = pair()
  let packets : Array[Bytes] = []
  a.observe_updates("capture", packet => packets.push(packet))
  a.dispatch(Select(2, 2))
  a.dispatch(Insert("first"))
  a.dispatch(Insert("second"))
  a.dispatch(Insert("third"))
  for index = packets.length() - 1; index >= 0; index = index - 1 {
    b.receive(packets[index]).unwrap()
  }
  for packet in packets {
    b.receive(packet).unwrap()
  }
  assert_eq(a.view().snapshot.document, b.view().snapshot.document)
  let old_vector = b.state_vector()
  a.dispatch(Insert("reconnect"))
  a.dispatch(ToggleMark(Bold))
  a.dispatch(Insert("bold"))
  let delta = a.diff(old_vector).unwrap()
  b.receive(delta).unwrap()
  b.receive(delta).unwrap()
  assert_eq(a.view().snapshot.document, b.view().snapshot.document)
  assert_true(a.diff(b"invalid") is Err(_))
  b.dispatch(Undo)
  assert_eq(a.view().snapshot.document, b.view().snapshot.document) // Imports do not enter local history.
  a.unobserve_updates("capture")
  let count = packets.length()
  a.dispatch(Insert("unobserved"))
  assert_eq(packets.length(), count)
  a.destroy()
  a.destroy()
  a.dispatch(Insert("disposed"))
  assert_true(a.receive(delta) is Err(_))
}

///|
test "concurrent mixed edits converge and sequential projection matches the planner" {
  let (a, b) = pair()
  let mut seed = 17
  fn random(limit : Int32) -> Int32 {
    seed = (seed * 251 + 17) % 65521
    seed % limit
  }
  for round = 0; round < 50; round = round + 1 {
    for peer in [a, b] {
      for index = 0; index < 3; index = index + 1 {
        let length = peer.view().snapshot.document.plain_text().length()
        let left = random(length + 1)
        let right = if random(4) == 0 { random(length + 1) } else { left }
        peer.dispatch(Select(left, right))
        let command : @core.Command = match random(9) {
          0 => Insert("x")
          1 => Insert("🚀")
          2 => Insert("\n")
          3 => Backspace
          4 => ToggleMark(Bold)
          5 => ToggleMark(Italic)
          6 => ToggleQuote
          7 => SetKind(Heading(2))
          _ => Insert("")
        }
        let expected = peer.state.apply(command).snapshot().document
        peer.dispatch(command)
        assert_eq(peer.view().snapshot.document, expected)
        assert_eq(peer.view().snapshot.document.validate(), None)
      }
    }
    exchange(a, b)
    if round % 5 == 0 {
      a.dispatch(Undo)
      b.dispatch(Undo)
      exchange(a, b)
    }
    if round % 7 == 0 {
      a.dispatch(Redo)
      b.dispatch(Redo)
      exchange(a, b)
    }
  }
}

///|
test "exiting an empty quoted heading updates its kind and history atomically" {
  let doc : @core.Document = {
    blocks: [Quote("q", [Text("h", Heading(2), [])])],
  }
  let a = Session::new(client_id=1UL, initial=doc).unwrap()
  a.dispatch(Insert("\n"))
  assert_eq(a.view().snapshot.document.blocks, [@core.Block::paragraph("h", "")])
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, doc)
  a.dispatch(Redo)
  assert_eq(a.view().snapshot.document.blocks, [@core.Block::paragraph("h", "")])
}

///|
test "history cleanup preserves the document transport and future undo" {
  let (a, b) = pair()
  a.dispatch(Insert("first"))
  a.dispatch(Insert("second"))
  a.dispatch(Undo)
  assert_true(a.view().can_undo)
  assert_true(a.view().can_redo)
  exchange(a, b)
  let before = a.view().snapshot
  let vector = a.state_vector()
  let notifications : Array[Bool] = []
  a.observe("history", () => notifications.push(a.view().can_undo))
  a.clear_history().unwrap()
  assert_eq(notifications, [false])
  assert_eq(a.view().snapshot, before)
  assert_eq(a.state_vector(), vector)
  assert_true(!a.view().can_undo && !a.view().can_redo)
  a.dispatch(Redo)
  assert_eq(a.view().snapshot, before)
  b.dispatch(Insert("remote"))
  exchange(a, b)
  let remote = a.view().snapshot.document
  a.dispatch(Insert("next"))
  a.dispatch(Undo)
  assert_eq(a.view().snapshot.document, remote)
  a.dispatch(BeginComposition)
  assert_true(a.clear_history() is Err(_))
  a.dispatch(EndComposition)
  a.destroy()
  assert_true(a.clear_history() is Err(_))
}
