///|
#derive(Eq)
priv struct State {
  hover : String
  focus : String
  dismissed : String
  pending : String
  shown : String
  revision : Int32
}

///|
fn State::new() -> State {
  { hover: "", focus: "", dismissed: "", pending: "", shown: "", revision: 0, }
}

///|
priv enum Msg {
  Hover(String)
  Leave(String)
  Focus(String)
  Blur(String)
  Gone(String)
  Dismiss
  Open(String, Int32)
  Close(Int32)
}

///|
priv enum Wait {
  OpenAfter(String, Int32, Int32)
  CloseAfter(Int32)
}

///|
fn State::target(self : State) -> String {
  if self.hover.is_empty() {
    self.focus
  } else {
    self.hover
  }
}

///|
/// Tickets retire delayed work when a trigger changes, disappears or dismisses.
fn update(state : State, msg : Msg) -> (State, Wait?) {
  if msg is Open(target, revision) {
    if state.revision == revision &&
      state.pending == target &&
      state.target() == target &&
      state.dismissed != target {
      return ({ ..state, shown: target, pending: "", }, None)
    }
    return (state, None)
  }
  if msg is Close(revision) {
    if state.revision == revision && state.target().is_empty() {
      return ({ ..state, shown: "", }, None)
    }
    return (state, None)
  }
  if msg is Dismiss {
    return (
      {
        ..state,
        dismissed: state.target(),
        shown: "",
        pending: "",
        revision: state.revision + 1,
      },
      None,
    )
  }
  let next = match msg {
    Hover(id) => { ..state, hover: id, }
    Leave(id) =>
      { ..state, hover: if state.hover == id { "" } else { state.hover }, }
    Focus(id) => { ..state, focus: id, }
    Blur(id) =>
      { ..state, focus: if state.focus == id { "" } else { state.focus }, }
    Gone(id) =>
      {
        ..state,
        hover: if state.hover == id {
          ""
        } else {
          state.hover
        },
        focus: if state.focus == id {
          ""
        } else {
          state.focus
        },
        shown: if state.shown == id {
          ""
        } else {
          state.shown
        },
      }
    _ => state
  }
  let target = next.target()
  let next = if target != state.target() {
    { ..next, dismissed: "", }
  } else {
    next
  }
  if !target.is_empty() && target == next.dismissed {
    return (next, None)
  }
  if target == next.shown && !target.is_empty() {
    return ({ ..next, pending: "", revision: next.revision + 1, }, None)
  }
  if target == next.pending && !target.is_empty() {
    return (next, None)
  }
  let revision = next.revision + 1
  if target.is_empty() {
    return (
      { ..next, pending: "", revision, },
      if next.shown.is_empty() {
        None
      } else {
        Some(CloseAfter(revision))
      },
    )
  }
  (
    { ..next, pending: target, shown: "", revision, },
    Some(
      OpenAfter(
        target,
        revision,
        if state.shown.is_empty() {
          500
        } else {
          100
        },
      ),
    ),
  )
}
