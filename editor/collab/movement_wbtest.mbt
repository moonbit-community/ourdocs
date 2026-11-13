///|
test "structural neighbor moves converge and retain containers through undo and reload" {
  for kind in [@core.Paragraph, @core.Divider, @core.BulletedList] {
    for nested in [false, true] {
      for after in [false, true] {
        let source : @core.Block = Text("source", kind, [])
        let quote : @core.Block = Quote("q", [
          @core.Block::paragraph("a", "A"),
          Quote("inner", [Text("b", Divider, [])]),
          Text("c", BulletedList, [{ text: "C", marks: [Bold], }]),
        ])
        let siblings = if after { [source, quote] } else { [quote, source] }
        let document : @core.Document = {
          blocks: if nested {
            [Quote("outer", siblings)]
          } else {
            siblings
          },
        }
        let a = Session::new(client_id=870UL, initial=document).unwrap()
        let b = Session::join(client_id=871UL, a.export_update()).unwrap()
        defer a.destroy()
        defer b.destroy()
        let target = document.block_move_target("source", after).unwrap()
        let command : @core.Command = MoveBlockTo(
          "source",
          if after {
            After(target)
          } else {
            Before(target)
          },
        )
        let expected = @core.State::new(document)
          .unwrap()
          .apply(command)
          .snapshot().document
        a.dispatch(command)
        exchange(a, b)
        assert_eq(a.view().snapshot.document, expected)
        assert_eq(b.view().snapshot.document, expected)
        let reloaded = Session::join(client_id=872UL, a.export_update()).unwrap()
        defer reloaded.destroy()
        assert_eq(reloaded.view().snapshot.document, expected)
        a.dispatch(Undo)
        exchange(a, b)
        assert_eq(a.view().snapshot.document, document)
        assert_eq(b.view().snapshot.document, document)
        a.dispatch(Redo)
        exchange(a, b)
        assert_eq(a.view().snapshot.document, expected)
        assert_eq(b.view().snapshot.document, expected)
      }
    }
  }
}
