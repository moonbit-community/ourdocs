///|
fn slash_event(
  kind : String,
  text~ : String = "",
  start~ : Int32 = 0,
  end~ : Int32 = start,
  focus~ : Int32 = start,
) -> @browser.InputEvent {
  {
    kind,
    text,
    start,
    end,
    anchor: focus,
    focus,
    inside_code: None,
    empty_code_side: None,
    paste_options: None,
  }
}

///|
test "slash menu starts from local slash input and updates within that input session" {
  let started = slash_input(
    Closed,
    slash_event("text", text="/", focus=1),
    menu_snapshot("/", 1),
  )
  assert_true(started is Slash("one", "", 0, 1))
  let queried = slash_input(
    started,
    slash_event("text", text="im", start=1, focus=3),
    menu_snapshot("/im", 3),
  )
  assert_true(queried is Slash("one", "im", 0, 3))
  let erased = slash_input(
    queried,
    slash_event("backspace", start=3, focus=2),
    menu_snapshot("/i", 2),
  )
  assert_true(erased is Slash("one", "i", 0, 2))
  assert_true(
    slash_input(
      queried,
      slash_event("text", text=" ", start=3, focus=4),
      menu_snapshot("/im ", 4),
    )
    is Closed,
  )
  assert_true(
    slash_input(
      Closed,
      slash_event("text", text="/image", focus=6),
      menu_snapshot("/image", 6),
    )
    is Slash("one", "image", 0, 6),
  )
}

///|
test "existing slash text cannot activate on caret focus undo or remote edits" {
  let snapshot = menu_snapshot("/image", 6)
  for kind in ["select", "focus", "blur", "undo", "redo", "compositionend"] {
    assert_true(
      slash_input(Closed, slash_event(kind, focus=6), snapshot) is Closed,
    )
  }
  assert_true(
    slash_input(
      Closed,
      slash_event("text", text="e", start=5, focus=6),
      snapshot,
    )
    is Closed,
  )
  assert_true(
    slash_input(
      Closed,
      slash_event("replace", text="/image", focus=6),
      snapshot,
    )
    is Closed,
  )
  assert_true(
    slash_input(
      Closed,
      slash_event("text", text="/", start=2, focus=6),
      snapshot,
    )
    is Closed,
  )
}

///|
test "leaving a slash session or cancelling an action cannot reopen it by moving back" {
  let active = slash_state(menu_snapshot("/image", 6))
  let moved = slash_input(
    active,
    slash_event("select", focus=3),
    menu_snapshot("/image", 3),
  )
  assert_true(moved is Closed)
  assert_true(
    slash_input(
      moved,
      slash_event("select", focus=6),
      menu_snapshot("/image", 6),
    )
    is Closed,
  )
  assert_true(
    slash_input(
      Closed,
      slash_event("text", text="s", start=6, focus=7),
      menu_snapshot("/images", 7),
    )
    is Closed,
  )
  assert_true(
    slash_input(
      active,
      slash_event("select", focus=6),
      menu_snapshot("/image", 6),
    ) ==
    active,
  )
}
