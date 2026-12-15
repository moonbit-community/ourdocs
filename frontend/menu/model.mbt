///|
/// IDs are stable and unique among siblings. Separators are never actionable.
#derive(Eq, Debug)
pub(all) struct Item {
  id : String
  label : String
  detail : String
  icon : String
  disabled : Bool
  separator : Bool
  children : Array[Item]
  default_action : String?
  checked : Bool?
  radio : Bool
}

///|
pub fn Item::new(
  id : String,
  label : String,
  detail~ : String = "",
  icon~ : String = "",
  disabled~ : Bool = false,
  children~ : Array[Item] = [],
  default_action~ : String? = None,
  checked~ : Bool? = None,
  radio~ : Bool = false,
) -> Item {
  {
    id,
    label,
    detail,
    icon,
    disabled,
    separator: false,
    children,
    default_action,
    checked,
    radio,
  }
}

///|
pub fn Item::separator(label~ : String = "") -> Item {
  {
    id: "",
    label,
    detail: "",
    icon: "",
    disabled: true,
    separator: true,
    children: [],
    default_action: None,
    checked: None,
    radio: false,
  }
}

///|
/// Activation and expansion are separate: previewing a submenu does not move
/// keyboard navigation into it. State stores identities, never DOM indices.
#derive(Eq, Debug)
pub(all) struct State {
  active : Array[String]
  expanded : Array[String]
  depth : Int32
  search : String
  searched_at : Double
}

///|
pub fn State::new() -> State {
  { active: [], expanded: [], depth: 0, search: "", searched_at: 0, }
}

///|
#derive(Eq, Debug)
pub(all) enum Event {
  Open(String, Bool)
  Preview(String)
  Next
  Previous
  First
  Last
  OpenChild
  Back
  Parent
  Activate
  Hover(Int32, String)
  Click(Int32, String)
  EnterChild(Int32, String)
  Search(String, Double)
  Dismiss(Bool)
}

///|
#derive(Eq, Debug)
pub(all) enum Effect {
  None
  Run(String)
  Close(Bool)
}

///|
#derive(Eq, Debug)
pub(all) struct Transition {
  state : State
  effect : Effect
}

///|
pub fn State::items(
  self : State,
  root : Array[Item],
  depth : Int32,
) -> Array[Item] {
  let mut items = root
  for level in 0..<depth {
    guard self.expanded.get(level) is Some(id) else { return [] }
    guard items.iter().find_first(item => item.id == id && !item.disabled)
      is Some(parent) else {
      return []
    }
    items = parent.children
  }
  items
}

///|
pub fn State::active_id(self : State, depth : Int32) -> String {
  self.active.get(depth).unwrap_or("")
}

///|
fn prefix(values : Array[String], count : Int32) -> Array[String] {
  values[:count.min(values.length()).max(0)].to_owned()
}

///|
fn State::choose(
  self : State,
  items : Array[Item],
  depth : Int32,
  id : String,
) -> State {
  guard depth >= 0 && depth <= self.expanded.length() else { return self }
  guard self
    .items(items, depth)
    .iter()
    .find_first(item => item.id == id && !item.disabled && !item.separator)
    is Some(item) else {
    return self
  }
  if self.depth == depth &&
    self.active_id(depth) == id &&
    (item.children.is_empty() || self.expanded.get(depth) == Some(id)) {
    return self
  }
  let active = prefix(self.active, depth)
  active.push(id)
  let expanded = prefix(self.expanded, depth)
  if !item.children.is_empty() {
    expanded.push(id)
  }
  { ..self, active, expanded, depth, }
}

///|
/// Reconcile dynamic schemas (filtering, remote edits and capability changes).
pub fn State::reconcile(self : State, items : Array[Item]) -> State {
  let active : Array[String] = []
  let expanded : Array[String] = []
  let mut current = items
  for depth in 0..<=self.expanded.length() {
    guard self.active.get(depth) is Some(id) else { break }
    guard current
      .iter()
      .find_first(item => item.id == id && !item.disabled && !item.separator)
      is Some(item) else {
      break
    }
    active.push(id)
    if self.expanded.get(depth) != Some(id) || item.children.is_empty() {
      break
    }
    expanded.push(id)
    current = item.children
  }
  { ..self, active, expanded, depth: self.depth.min(expanded.length()), }
}

///|
fn State::enter(self : State, root : Array[Item]) -> State {
  let items = self
    .items(root, self.depth)
    .filter(item => !item.disabled && !item.separator)
  let id = if self.active_id(self.depth).is_empty() {
    items.get(0).map(item => item.id).unwrap_or("")
  } else {
    self.active_id(self.depth)
  }
  let chosen = self.choose(root, self.depth, id)
  guard chosen.expanded.get(chosen.depth) == Some(id) else { return chosen }
  let children = chosen
    .items(root, chosen.depth + 1)
    .filter(item => !item.disabled && !item.separator)
  match children.get(0) {
    Some(child) => chosen.choose(root, chosen.depth + 1, child.id)
    None => chosen
  }
}

///|
pub fn update(
  items : Array[Item],
  state : State,
  event : Event,
  radio_group~ : Array[String] = [],
) -> Transition {
  let state = state.reconcile(items)
  let none = fn(next) { Transition::{ state: next, effect: None, } }
  match event {
    Preview(_) => none(State::new())
    Open(_, last) =>
      update(items, State::new(), if last { Last } else { First })
    Dismiss(restore) => { state: State::new(), effect: Close(restore), }
    OpenChild | Parent if state.depth == 0 &&
      radio_group.contains(state.active_id(0)) => {
      // Resolve rapid key presses against menu state before the DOM is rendered.
      let choices = items.filter(item => {
        !item.disabled && radio_group.contains(item.id)
      })
      guard choices.search_by(item => item.id == state.active_id(0))
        is Some(index) else {
        return none(state)
      }
      let step = if event is OpenChild { 1 } else { choices.length() - 1 }
      let id = choices[(index + step) % choices.length()].id
      none({ ..state.choose(items, 0, id), search: "", })
    }
    Parent if state.depth == 0 && state.expanded.is_empty() => none(state)
    Back | Parent =>
      if state.depth > 0 || !state.expanded.is_empty() {
        let depth = if state.depth > 0 { state.depth - 1 } else { 0 }
        none({
          ..state,
          active: prefix(state.active, depth + 1),
          expanded: prefix(state.expanded, depth),
          depth,
          search: "",
        })
      } else {
        { state: State::new(), effect: Close(true), }
      }
    Hover(depth, id) => none(state.choose(items, depth, id))
    Click(depth, id) => {
      if !state
        .items(items, depth)
        .any(item => item.id == id && !item.disabled && !item.separator) {
        return none(state)
      }
      let chosen = state.choose(items, depth, id)
      if chosen.active_id(depth) != id {
        return none(state)
      }
      update(items, chosen, Activate)
    }
    EnterChild(depth, id) => {
      let chosen = state.choose(items, depth, id)
      if chosen.active_id(depth) == id {
        none(chosen.enter(items))
      } else {
        none(state)
      }
    }
    OpenChild => none(state.enter(items))
    Activate => {
      let candidates = state.items(items, state.depth)
      let id = state.active_id(state.depth)
      let item = candidates
        .iter()
        .find_first(item => {
          !item.disabled && !item.separator && (id.is_empty() || item.id == id)
        })
      match item {
        Some(item) if item.default_action is Some(action) =>
          { state, effect: Run(action), }
        Some(item) if !item.children.is_empty() => none(state.enter(items))
        Some(item) => { state, effect: Run(item.id), }
        None => none(state)
      }
    }
    Next | Previous | First | Last => {
      let candidates = state
        .items(items, state.depth)
        .filter(item => !item.disabled && !item.separator)
      if candidates.is_empty() {
        return none(state)
      }
      let mut current = -1
      for i, item in candidates {
        if item.id == state.active_id(state.depth) {
          current = i
        }
      }
      let index = match event {
        First => 0
        Last => candidates.length() - 1
        Previous =>
          if current <= 0 {
            candidates.length() - 1
          } else {
            current - 1
          }
        _ => (current + 1) % candidates.length()
      }
      none({
        ..state.choose(items, state.depth, candidates[index].id),
        search: "",
      })
    }
    Search(text, now) => {
      let text = text.to_lower()
      let query = if now - state.searched_at > 700 {
        text
      } else {
        state.search + text
      }
      let repeated = !query.is_empty() &&
        query.iter().all(char => char == query.iter().next().unwrap())
      let needle = if repeated { text } else { query }
      let candidates = state
        .items(items, state.depth)
        .filter(item => !item.disabled && !item.separator)
      let mut current = -1
      for i, item in candidates {
        if item.id == state.active_id(state.depth) {
          current = i
        }
      }
      for step in 1..<=candidates.length() {
        let item = candidates[(current + step) % candidates.length()]
        if item.label.to_lower().has_prefix(needle) {
          return none({
            ..state.choose(items, state.depth, item.id),
            search: query,
            searched_at: now,
          })
        }
      }
      none({ ..state, search: query, searched_at: now, })
    }
  }
}

///|
pub extend Item with Eq::{equal, not_equal}

///|
pub extend Item with @debug.Debug::{to_repr}

///|
pub extend State with Eq::{equal, not_equal}

///|
pub extend State with @debug.Debug::{to_repr}

///|
pub extend Event with Eq::{equal, not_equal}

///|
pub extend Event with @debug.Debug::{to_repr}

///|
pub extend Effect with Eq::{equal, not_equal}

///|
pub extend Effect with @debug.Debug::{to_repr}

///|
pub extend Transition with Eq::{equal, not_equal}

///|
pub extend Transition with @debug.Debug::{to_repr}
