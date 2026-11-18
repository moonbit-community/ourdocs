///|
test "level four headings retain their type beside lists through collaboration and reload" {
  let initial : @core.Document = {
    blocks: [
      Text("h", Heading(4), [{ text: "Detail", marks: [Bold], }]),
      Text("list", BulletedList, [{ text: "Bullet", marks: [], }]),
    ],
  }
  let alice = Session::new(client_id=1901UL, initial~).unwrap()
  defer alice.destroy()
  assert_eq(alice.required_schema(), 10)
  let bob = Session::join(client_id=1902UL, alice.export_update()).unwrap()
  defer bob.destroy()
  assert_eq(bob.view().snapshot.document, initial)
  alice.dispatch(SetKind(Heading(2)))
  exchange(alice, bob)
  assert_eq(bob.view().snapshot.document.leaves()[0].kind, @core.Heading(2))
  alice.dispatch(Undo)
  exchange(alice, bob)
  assert_eq(bob.view().snapshot.document, initial)
  let reloaded = Session::join(client_id=1903UL, alice.export_update()).unwrap()
  defer reloaded.destroy()
  assert_eq(reloaded.view().snapshot.document, initial)
}
