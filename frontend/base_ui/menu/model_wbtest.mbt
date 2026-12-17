///|
fn fixture() -> Array[Item] {
  [
    Item::new("turn", "Turn into", children=[
      Item::new("paragraph", "Paragraph"),
      Item::new("disabled", "Unavailable", disabled=true),
      Item::separator(),
      Item::new("heading", "Heading"),
      Item::new("more", "More", children=[Item::new("deep", "Nested action")]),
    ]),
    Item::separator(),
    Item::new("disabled", "Unavailable", disabled=true),
    Item::new("copy", "Copy"),
    Item::new("cut", "Cut"),
    Item::new("delete", "Delete"),
  ]
}

///|
test "navigation skips disabled entries and separators, wraps, and supports boundaries" {
  let items = fixture()
  let initial = State::new()
  let last = update(items, initial, Previous).state
  assert_eq(last.active_id(0), "delete")
  assert_eq(update(items, last, Next).state.active_id(0), "turn")
  let first = update(items, initial, First).state
  assert_eq(first.active_id(0), "turn")
  assert_eq(first.expanded, ["turn"])
  assert_eq(update(items, first, Next).state.active_id(0), "copy")
  assert_eq(update(items, first, Last).state.active_id(0), "delete")
  assert_eq(update(items, first, Hover(0, "disabled")).state, first)
  assert_eq(update(items, first, Click(0, "disabled")).effect, None)
  assert_eq(update([], initial, Activate).effect, None)
}

///|
test "consecutive horizontal moves use the active radio item before rendering" {
  let items = [
    Item::new("settings", "Settings"),
    Item::new("light", "Light", radio=true, checked=Some(false)),
    Item::new("dark", "Dark", radio=true, checked=Some(true)),
    Item::new(
      "system",
      "System",
      radio=true,
      checked=Some(false),
      disabled=true,
    ),
    Item::new("logout", "Sign out"),
  ]
  let radio_group = ["light", "dark", "system"]
  let first = update(items, State::new(), First).state
  let light = update(items, first, Next).state
  let dark = update(items, light, OpenChild, radio_group~).state
  assert_eq(dark.active_id(0), "dark")
  assert_eq(
    update(items, dark, OpenChild, radio_group~).state.active_id(0),
    "light",
  )
  let back = update(items, dark, Parent, radio_group~).state
  assert_eq(update(items, back, Activate).effect, Run("light"))
  assert_eq(update(items, first, Parent, radio_group~).state, first)
}

///|
test "hover previews without stealing parent navigation; keyboard enters and exits nested menus" {
  let items = fixture()
  let hovered = update(items, State::new(), Hover(0, "turn")).state
  assert_eq(hovered.depth, 0)
  assert_eq(hovered.expanded, ["turn"])
  assert_eq(hovered.active_id(1), "")
  assert_eq(update(items, hovered, Next).state.active_id(0), "copy")
  let child = update(items, hovered, OpenChild).state
  assert_eq(child.depth, 1)
  assert_eq(child.active_id(1), "paragraph")
  let heading = update(items, child, Next).state
  assert_eq(heading.active_id(1), "heading")
  let grandchild = update(items, update(items, heading, Next).state, Activate).state
  assert_eq(grandchild.depth, 2)
  assert_eq(update(items, grandchild, Activate).effect, Run("deep"))
  let parent = update(items, child, Back).state
  assert_eq(parent.depth, 0)
  assert_eq(parent.active_id(0), "turn")
  assert_eq(parent.expanded, [])
  assert_eq(update(items, parent, Back).effect, Close(true))
  assert_eq(update(items, hovered, Back).state.expanded, [])
  assert_eq(update(items, child, Dismiss(false)).effect, Close(false))
}

///|
test "pointer and click use the same hierarchy and stable command identity" {
  let items = fixture()
  let parent = update(items, State::new(), Hover(0, "turn")).state
  let child = update(items, parent, Hover(1, "heading")).state
  assert_eq(child.depth, 1)
  assert_eq(child.expanded, ["turn"])
  assert_eq(update(items, child, Hover(0, "turn")).state.depth, 0)
  assert_eq(update(items, child, Click(1, "heading")).effect, Run("heading"))
  assert_eq(update(items, child, Hover(0, "copy")).state.expanded, [])
  assert_eq(update(items, State::new(), Click(1, "heading")).effect, None)
}

///|
test "typeahead supports repeated letters, prefixes and timeouts" {
  let items = fixture()
  let copy = update(items, State::new(), Search("c", 1000)).state
  assert_eq(copy.active_id(0), "copy")
  let cut = update(items, copy, Search("c", 1100)).state
  assert_eq(cut.active_id(0), "cut")
  assert_eq(update(items, cut, Search("c", 1200)).state.active_id(0), "copy")
  let prefix = update(items, copy, Search("u", 1200)).state
  assert_eq(prefix.active_id(0), "cut")
  assert_eq(
    update(items, prefix, Search("d", 3000)).state.active_id(0),
    "delete",
  )
}

///|
test "dynamic removal and filtering discard stale identities and expansion" {
  let items = fixture()
  let child = update(items, update(items, State::new(), First).state, OpenChild).state
  assert_eq(child.reconcile([Item::new("copy", "Copy")]), State::new())
  assert_eq(
    update([Item::new("new", "New")], child, Next).state.active_id(0),
    "new",
  )
  assert_eq(update(items, State::new(), Hover(99, "copy")).state, State::new())
}

///|
test "invalid pointer targets never activate a fallback command" {
  let items = fixture()
  assert_eq(update(items, State::new(), Click(0, "")).effect, None)
  assert_eq(update(items, State::new(), Parent).effect, None)
  assert_eq(
    update(items, State::new(), Open("target", true)).state.active_id(0),
    "delete",
  )
}

///|
test "a parent may run a default action while right and hover expose children" {
  let items = [
    Item::new("insert", "Insert", default_action=Some("insert:paragraph"), children=[
      Item::new("insert:code", "Code"),
    ]),
  ]
  let active = update(items, State::new(), First).state
  assert_eq(active.expanded, ["insert"])
  assert_eq(update(items, active, Activate).effect, Run("insert:paragraph"))
  assert_eq(
    update(items, active, Click(0, "insert")).effect,
    Run("insert:paragraph"),
  )
  let child = update(items, active, OpenChild).state
  assert_eq(child.depth, 1)
  assert_eq(update(items, child, Activate).effect, Run("insert:code"))
}
