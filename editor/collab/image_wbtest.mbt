///|
fn collab_image_attrs() -> @core.ImageAttributes {
  @core.ImageAttributes::new("att-" + "b".repeat(32), "图示", dimensions={
    width: 600,
    height: 240,
  })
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

///|
test "selecting the preceding image is local and only its second Backspace is undoable" {
  let initial : @core.Document = {
    blocks: [
      Text("image", Image(collab_image_attrs()), []),
      @core.Block::paragraph("p", "After image"),
    ],
  }
  let alice = Session::new(client_id=721UL, initial~).unwrap()
  defer alice.destroy()
  let bob = Session::join(client_id=722UL, alice.export_update()).unwrap()
  defer bob.destroy()
  let before = alice.export_update()
  alice.dispatch(Select(2, 2))
  alice.dispatch(Backspace)
  assert_eq(alice.export_update(), before)
  assert_eq(alice.view().snapshot.selection.anchor.block, "image")
  assert_eq(alice.view().snapshot.selection.anchor.offset, 0)
  assert_eq(alice.view().snapshot.selection.focus.offset, 1)
  alice.dispatch(Backspace)
  bob.receive(alice.export_update()).unwrap()
  assert_eq(alice.view().snapshot.document, bob.view().snapshot.document)
  assert_eq(alice.view().snapshot.document.blocks, [
    @core.Block::paragraph("p", "After image"),
  ])
  alice.dispatch(Undo)
  assert_eq(alice.view().snapshot.document, initial)
  assert_eq(alice.required_schema(), 7)
}

///|
test "image alignment is shared and supports undo without changing the attachment" {
  let attrs = collab_image_attrs()
  let alice = Session::new(client_id=731UL, initial={
    blocks: [Text("image", Image(attrs), [])],
  }).unwrap()
  defer alice.destroy()
  let bob = Session::join(client_id=732UL, alice.export_update()).unwrap()
  defer bob.destroy()
  let initial = alice.export_update()
  alice.dispatch(SetImageAlignment("image", Center))
  assert_eq(alice.export_update(), initial)
  alice.dispatch(SetImageAlignment("image", Left))
  bob.receive(alice.export_update()).unwrap()
  assert_eq(
    bob.view().snapshot.document.block("image"),
    Some(Text("image", Image({ ..attrs, alignment: Some(Left), }), [])),
  )
  alice.dispatch(Undo)
  bob.receive(alice.export_update()).unwrap()
  assert_eq(
    bob.view().snapshot.document.block("image"),
    Some(Text("image", Image(attrs), [])),
  )
  alice.dispatch(Redo)
  bob.receive(alice.export_update()).unwrap()
  bob.dispatch(DuplicateBlock("image"))
  for leaf in bob.view().snapshot.document.leaves() {
    assert_true(leaf.kind is Image({ alignment: Some(Left), .. }))
  }
  assert_eq(bob.required_schema(), 7)
}

///|
test "concurrent alignment and HiDPI changes merge independently" {
  let attrs = collab_image_attrs()
  let alice = Session::new(client_id=741UL, initial={
    blocks: [Text("image", Image(attrs), [])],
  }).unwrap()
  defer alice.destroy()
  let bob = Session::join(client_id=742UL, alice.export_update()).unwrap()
  defer bob.destroy()
  alice.dispatch(SetImageAlignment("image", Left))
  bob.dispatch(ToggleImageHiDpi("image"))
  alice.receive(bob.export_update()).unwrap()
  bob.receive(alice.export_update()).unwrap()
  let combined = { ..attrs, alignment: Some(Left), hi_dpi: Some(true), }
  let expected : @core.Block? = Some(Text("image", Image(combined), []))
  assert_eq(alice.view().snapshot.document.block("image"), expected)
  assert_eq(bob.view().snapshot.document.block("image"), expected)
  bob.dispatch(Undo)
  alice.receive(bob.export_update()).unwrap()
  assert_eq(
    alice.view().snapshot.document.block("image"),
    Some(Text("image", Image({ ..combined, hi_dpi: None, }), [])),
  )
  bob.dispatch(Redo)
  let restored = Session::join(client_id=743UL, bob.export_update()).unwrap()
  defer restored.destroy()
  assert_eq(restored.view().snapshot.document.block("image"), expected)
}
