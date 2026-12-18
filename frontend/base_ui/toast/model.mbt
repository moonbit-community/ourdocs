///|
#derive(Eq, @json.ToJson, @json.FromJson)
pub(all) enum Tone {
  Info
  Success
  Error
}

///|
#derive(Eq)
priv struct Notice {
  id : String
  message : String
  action : String
  tone : Tone
  remaining : Int32
  hovered : Bool
  focused : Bool
  closing : Bool
  revision : Int32
}

///|
#derive(Eq)
priv struct State {
  items : Array[Notice]
  suspended : Bool
  revision : Int32
}

///|
priv enum Msg {
  Show(String, String, Tone, Int32, String)
  Dismiss(String)
  Removed(String, Int32)
  Hover(String, Bool)
  Focus(String, Bool)
  Suspend(Bool)
  Tick
}

///|
fn update(state : State, msg : Msg) -> State {
  match msg {
    Show(id, message, tone, duration, action) => {
      if message.trim().is_empty() {
        return state
      }
      let item = {
        id,
        message,
        action,
        tone,
        remaining: if duration <= 0 {
          -1
        } else {
          duration.max(1000)
        },
        hovered: false,
        focused: false,
        closing: false,
        revision: state.revision + 1,
      }
      let items = state.items.copy()
      if items.search_by(item => item.id == id) is Some(index) {
        items[index] = {
          ..item,
          hovered: items[index].hovered,
          focused: items[index].focused,
        }
      } else {
        if items.length() >= 3 {
          items.remove(0) |> ignore
        }
        items.push(item)
      }
      { ..state, items, revision: state.revision + 1, }
    }
    Dismiss(id) =>
      {
        ..state,
        items: state.items.map(item => {
          if item.id == id {
            { ..item, closing: true, }
          } else {
            item
          }
        }),
      }
    Removed(id, revision) =>
      {
        ..state,
        items: state.items.filter(item => {
          item.id != id || !item.closing || item.revision != revision
        }),
      }
    Hover(id, hovered) =>
      {
        ..state,
        items: state.items.map(item => {
          if item.id == id {
            { ..item, hovered, }
          } else {
            item
          }
        }),
      }
    Focus(id, focused) =>
      {
        ..state,
        items: state.items.map(item => {
          if item.id == id {
            { ..item, focused, }
          } else {
            item
          }
        }),
      }
    Suspend(suspended) => { ..state, suspended, }
    Tick if !state.suspended => {
      let items = state.items.filter_map(item => {
        if item.closing || item.remaining < 0 || item.hovered || item.focused {
          return Some(item)
        }
        if item.remaining <= 250 {
          return Some({ ..item, closing: true, })
        }
        Some({ ..item, remaining: item.remaining - 250, })
      })
      { ..state, items, }
    }
    _ => state
  }
}
