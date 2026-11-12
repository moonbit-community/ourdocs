///|
test "sibling insertion converges and one undo restores reference and neighbors" {
  for
    kind in [
      @core.Paragraph,
      @core.Heading(2),
      @core.CodeBlock("moonbit"),
      @core.Divider,
    ] {
    for after in [false, true] {
      for quoted in [false, true] {
        let doc : @core.Document = {
          blocks: [
            @core.Block::paragraph("a", "Before"),
            Quote("q", [
              @core.Block::paragraph("b", "Keep"),
              @core.Block::paragraph("c", "After"),
            ]),
          ],
        }
        let a = Session::new(client_id=11UL, initial=doc).unwrap()
        let b = Session::join(client_id=12UL, a.export_update()).unwrap()
        a.dispatch(InsertBlock({ reference: "b", kind, after, quoted, }))
        b.receive(a.export_update()).unwrap()
        let next = a.view().snapshot.document
        assert_eq(next.validate(), None)
        assert_eq(next, b.view().snapshot.document)
        assert_eq(next.leaves().length(), 4)
        assert_eq(next.leaves().filter(leaf => leaf.id == "b")[0].text, "Keep")
        a.dispatch(Undo)
        assert_eq(a.view().snapshot.document, doc)
        b.receive(a.export_update()).unwrap()
        assert_eq(b.view().snapshot.document, doc)
        a.dispatch(Redo)
        assert_eq(a.view().snapshot.document, next)
      }
    }
  }
}
