///|
test "underline and independent colors converge persist and undo without removing remote marks" {
  let (a, b) = pair()
  a.dispatch(Select(0, 5))
  b.dispatch(Select(0, 5))
  a.dispatch(ToggleMark(Underline))
  a.dispatch(SetForeground(Some(Blue)))
  b.dispatch(SetBackground(Some(LightYellow)))
  exchange(a, b)
  assert_eq(a.view().snapshot.document.leaves()[0].runs[0].marks, [
    Underline,
    Foreground(Blue),
    Background(LightYellow),
  ])
  let reloaded = Session::join(client_id=3UL, a.export_update()).unwrap()
  assert_eq(reloaded.view().snapshot.document, a.view().snapshot.document)
  a.dispatch(Undo)
  exchange(a, b)
  assert_eq(a.view().snapshot.document.leaves()[0].runs[0].marks, [
    Underline,
    Background(LightYellow),
  ])
  a.dispatch(Redo)
  exchange(a, b)
  a.dispatch(SetForeground(None))
  exchange(a, b)
  assert_eq(a.view().snapshot.document.leaves()[0].runs[0].marks, [
    Underline,
    Background(LightYellow),
  ])
  a.dispatch(SetBackground(None))
  exchange(a, b)
  assert_eq(a.view().snapshot.document.leaves()[0].runs[0].marks, [Underline])
}

///|
test "shared color attributes store only semantic keys" {
  let (a, _) = pair()
  a.dispatch(Select(0, 5))
  a.dispatch(SetForeground(Some(Red)))
  a.dispatch(SetBackground(Some(LightYellow)))
  let attributes = inline_attributes(
    a.view().snapshot.document.leaves()[0].runs[0].marks,
  )
  assert_true(attributes.contains(("foreground", @yrs.String("red"))))
  assert_true(attributes.contains(("background", @yrs.String("lightYellow"))))
  let reloaded = Session::join(client_id=3UL, a.export_update()).unwrap()
  assert_eq(reloaded.view().snapshot.document.leaves()[0].runs[0].marks, [
    Foreground(Red),
    Background(LightYellow),
  ])
}

///|
test "strikethrough converges, persists and participates in undo" {
  let (a, b) = pair()
  a.dispatch(Select(0, 5))
  b.dispatch(Select(0, 5))
  a.dispatch(ToggleMark(Strikethrough))
  exchange(a, b)
  assert_eq(a.view().snapshot.document.leaves()[0].runs[0].marks, [
    Strikethrough,
  ])
  let attributes = inline_attributes(
    a.view().snapshot.document.leaves()[0].runs[0].marks,
  )
  assert_true(attributes.contains(("strikethrough", @yrs.Bool(true))))
  let reloaded = Session::join(client_id=4UL, a.export_update()).unwrap()
  assert_eq(reloaded.view().snapshot.document, a.view().snapshot.document)
  a.dispatch(Undo)
  exchange(a, b)
  assert_eq(a.view().snapshot.document.leaves()[0].runs[0].marks, [])
  a.dispatch(Redo)
  exchange(a, b)
  assert_eq(a.view().snapshot.document.leaves()[0].runs[0].marks, [
    Strikethrough,
  ])
}
