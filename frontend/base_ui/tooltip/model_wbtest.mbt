///|
test "a delayed reveal cannot reopen an abandoned trigger" {
  let (pending, wait) = update(State::new(), Hover("first"))
  assert_true(
    wait is Some(OpenAfter("first", revision, 500)) &&
    revision == pending.revision,
  )
  let (changed, _) = update(pending, Hover("second"))
  let (stale, _) = update(changed, Open("first", pending.revision))
  assert_true(stale == changed)
  let (shown, _) = update(changed, Open("second", changed.revision))
  assert_eq(shown.shown, "second")
}

///|
test "the trigger to tooltip gap keeps a shown hint without a new reveal delay" {
  let (pending, _) = update(State::new(), Hover("one"))
  let (shown, _) = update(pending, Open("one", pending.revision))
  let (leaving, wait) = update(shown, Leave("one"))
  assert_true(
    wait is Some(CloseAfter(revision)) && revision == leaving.revision,
  )
  let (retained, wait) = update(leaving, Hover("one"))
  assert_eq(retained.shown, "one")
  assert_true(wait is None)
  let (stale, _) = update(retained, Close(leaving.revision))
  assert_eq(stale.shown, "one")
}

///|
test "Escape dismisses while hover or focus remains on the same trigger" {
  let (focused, _) = update(State::new(), Focus("one"))
  let (shown, _) = update(focused, Open("one", focused.revision))
  let (dismissed, _) = update(shown, Dismiss)
  assert_eq(dismissed.shown, "")
  let (same, wait) = update(dismissed, Hover("one"))
  assert_true(wait is None)
  assert_eq(same.shown, "")
  let (left, _) = update(same, Leave("one"))
  let (blurred, _) = update(left, Blur("one"))
  let (returned, wait) = update(blurred, Hover("one"))
  assert_true(wait is Some(OpenAfter("one", _, 500)))
  assert_eq(returned.dismissed, "")
}

///|
test "pointer dismissal cancels pending work and focused hints survive pointer leave" {
  let (hovered, _) = update(State::new(), Hover("one"))
  let (dismissed, _) = update(hovered, Dismiss)
  let (stale, _) = update(dismissed, Open("one", hovered.revision))
  assert_eq(stale.shown, "")
  let (focused, _) = update(State::new(), Focus("one"))
  let (shown, _) = update(focused, Open("one", focused.revision))
  let (hovered, _) = update(shown, Hover("one"))
  let (left, wait) = update(hovered, Leave("one"))
  assert_eq(left.shown, "one")
  assert_true(wait is None)
}

///|
test "switching visible hints is quick and removed triggers lose ownership" {
  let (pending, _) = update(State::new(), Hover("one"))
  let (shown, _) = update(pending, Open("one", pending.revision))
  let (second, wait) = update(shown, Hover("two"))
  assert_true(
    wait is Some(OpenAfter("two", revision, 100)) && revision == second.revision,
  )
  let (gone, _) = update(second, Gone("two"))
  let (stale, _) = update(gone, Open("two", second.revision))
  assert_eq(stale.hover, "")
  assert_eq(stale.shown, "")
}
