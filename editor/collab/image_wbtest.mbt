///|
fn collab_image_attrs() -> @core.ImageAttributes {
  { attachment_id: "att-" + "b".repeat(32), alt: "图示", width_percent: 100, }
}

///|
test "images converge preserve atomic anchors and remain undoable after moving" {
  let initial : @core.Document = { blocks: [@core.Block::paragraph("p", "")], }
  let alice = Session::new(client_id=701UL, initial~).unwrap()
  defer alice.destroy()
  let bob = Session::join(client_id=702UL, alice.export_update()).unwrap()
  defer bob.destroy()
  alice.dispatch(InsertImage(collab_image_attrs()))
  bob.receive(alice.export_update()).unwrap()
  assert_eq(alice.required_schema(), 7)
  assert_eq(alice.view().snapshot.document, bob.view().snapshot.document)
  let image = alice.view().snapshot.document.leaves()[0]
  assert_true(image.kind is Image(_))
  alice.dispatch(Select(image.start, image.start + 1))
  let anchors = alice.selection_anchors()
  let last = alice.view().snapshot.document.leaves().last().unwrap()
  alice.dispatch(MoveBlock(image.id, last.id, true))
  bob.receive(alice.export_update()).unwrap()
  assert_eq(alice.view().snapshot.document, bob.view().snapshot.document)
  assert_eq(
    alice.resolve_selection(anchors.0, anchors.1).unwrap().anchor.block,
    image.id,
  )
  alice.dispatch(DeleteBlock(image.id))
  assert_false(
    alice.view().snapshot.document.leaves().any(leaf => leaf.id == image.id),
  )
  alice.dispatch(Undo)
  assert_true(
    alice.view().snapshot.document
    .leaves()
    .any(leaf => leaf.id == image.id && leaf.kind is Image(_)),
  )
  let restored = Session::join(client_id=703UL, alice.export_update()).unwrap()
  defer restored.destroy()
  assert_eq(restored.view().snapshot.document, alice.view().snapshot.document)
}

///|
test "concurrent prose cannot be hidden by an image conversion" {
  let alice = Session::new(client_id=711UL, initial={
    blocks: [@core.Block::paragraph("p", "")],
  }).unwrap()
  defer alice.destroy()
  let bob = Session::join(client_id=712UL, alice.export_update()).unwrap()
  defer bob.destroy()
  alice.dispatch(InsertImage(collab_image_attrs()))
  bob.dispatch(Insert("Remote words"))
  alice.receive(bob.export_update()).unwrap()
  bob.receive(alice.export_update()).unwrap()
  assert_eq(alice.view().snapshot.document, bob.view().snapshot.document)
  assert_true(
    alice.view().snapshot.document.plain_text().contains("Remote words"),
  )
  assert_true(alice.view().snapshot.document.validate() is None)
}
