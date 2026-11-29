///|
fn empty_toasts() -> State {
  { items: [], suspended: false, revision: 0, }
}

///|
test "repeated IDs update one notice and reset its lifetime" {
  let first = update(empty_toasts(), Show("save", "Saving", Info, 1000, ""))
  let elapsed = update(first, Tick)
  assert_eq(elapsed.items[0].remaining, 750)
  let next = update(elapsed, Show("save", "Saved", Success, 4000, ""))
  assert_eq(next.items.length(), 1)
  assert_eq(next.items[0].message, "Saved")
  assert_true(next.items[0].tone == Success)
  assert_eq(next.items[0].remaining, 4000)
}

///|
test "expiry pauses for hover focus and modal suspension" {
  let initial = update(empty_toasts(), Show("one", "Saved", Success, 1000, ""))
  let hovered = update(initial, Hover("one", true))
  assert_true(update(hovered, Tick) == hovered)
  let focused = update(initial, Focus("one", true))
  assert_true(update(focused, Tick) == focused)
  let suspended = update(initial, Suspend(true))
  assert_true(update(suspended, Tick) == suspended)
  let mut next = update(suspended, Suspend(false))
  for _ in 0..<4 {
    next = update(next, Tick)
  }
  assert_true(next.items[0].closing)
  assert_true(
    update(next, Removed("one", next.items[0].revision)).items.is_empty(),
  )
}

///|
test "persistent notices remain until dismissed and stacking stays bounded" {
  let persistent = update(empty_toasts(), Show("one", "Error", Error, 0, ""))
  assert_true(update(persistent, Tick) == persistent)
  let mut state = persistent
  for id in ["two", "three", "four"] {
    state = update(state, Show(id, id, Info, 4000, ""))
  }
  assert_eq(state.items.length(), 3)
  assert_eq(state.items[0].id, "two")
  let dismissed = update(state, Dismiss("three"))
  assert_true(dismissed.items[1].closing)
  assert_eq(
    update(dismissed, Removed("three", dismissed.items[1].revision)).items.length(),
    2,
  )
  assert_true(
    update(empty_toasts(), Show("", " ", Info, 4000, "")).items.is_empty(),
  )
}

///|
test "reopening a toast cancels its previous exit removal" {
  let first = update(empty_toasts(), Show("save", "Saved", Success, 4000, ""))
  let closing = update(first, Dismiss("save"))
  let reopened = update(closing, Show("save", "Saved again", Success, 4000, ""))
  let stale = update(reopened, Removed("save", first.items[0].revision))
  assert_eq(stale.items.length(), 1)
  assert_true(!stale.items[0].closing)
}
