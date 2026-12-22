///|
test "inserting below code retains quote ancestry and concurrent source through undo" {
  for quoted in [false, true] {
    for moved in [false, true] {
      for source in ["", "fn main {\n  println(\"中文😀\")\n}\n"] {
        let code : @core.Block = Text(
          "code",
          CodeBlock("moonbit"),
          if source.is_empty() {
            []
          } else {
            [{ text: source, marks: [], }]
          },
        )
        let contents = [code, @core.Block::paragraph("next", "Keep after code")]
        let a = Session::new(client_id=9997UL, initial={
          blocks: [
            @core.Block::paragraph("before", "Before"),
            ..if quoted {
              [@core.Block::Quote("q", contents)]
            } else {
              contents
            },
            @core.Block::paragraph("after", "After"),
          ],
        }).unwrap()
        defer a.destroy()
        if moved {
          a.dispatch(MoveBlock("after", "before", false))
        }
        a.clear_history().unwrap()
        let before = a.view().snapshot.document
        let at = before.offset_of({ block: "code", offset: 0, })
        let b = Session::join(client_id=9998UL, a.export_update()).unwrap()
        defer b.destroy()
        let expected = @core.State::new(before, prefix="9997")
          .unwrap()
          .apply(Select(at, at))
          .apply(ExitCode)
          .snapshot()
        a.dispatch_group([Select(at, at), ExitCode])
        assert_eq(a.view().snapshot.document, expected.document)
        assert_eq(a.view().snapshot.selection, expected.selection)
        let inserted = expected.selection.focus.block
        assert_eq(
          expected.document.quote_paths()[inserted],
          before.quote_paths()["code"],
        )
        b.dispatch_group([Select(at, at), Insert("// remote\n")])
        exchange(a, b)
        let concurrent = a.view().snapshot.document
        let leaf = concurrent
          .leaves()
          .iter()
          .find_first(l => l.id == "code")
          .unwrap()
        assert_eq(leaf.kind, CodeBlock("moonbit"))
        assert_eq(leaf.text, "// remote\n" + source)
        a.dispatch(Undo)
        exchange(a, b)
        let undone = a.view().snapshot.document
        assert_eq(undone.leaves().length(), before.leaves().length())
        assert_false(undone.leaves().any(leaf => leaf.id == inserted))
        assert_eq(
          undone.leaves().iter().find_first(leaf => leaf.id == "code").unwrap().text,
          "// remote\n" + source,
        )
        a.dispatch(Redo)
        exchange(a, b)
        assert_eq(a.view().snapshot.document, concurrent)
        let reloaded = Session::join(client_id=9999UL, a.export_update()).unwrap()
        defer reloaded.destroy()
        assert_eq(reloaded.view().snapshot.document, concurrent)
        assert_eq(concurrent.validate(), None)
      }
    }
  }
}

///|
test "code conversion covers every physical piece of a reordered joined leaf" {
  let a = Session::new(client_id=948UL, initial={
    blocks: [
      @core.Block::paragraph("a", "before"),
      @core.Block::paragraph("b", "Middle"),
      Text("c", Paragraph, [{ text: "After\u2028tail", marks: [Bold], }]),
    ],
  }).unwrap()
  defer a.destroy()
  a.dispatch(MoveBlock("c", "a", true))
  a.dispatch(Replace(6, 7, ""))
  let joined = a.view().snapshot.document
  let expected = @core.State::new(joined)
    .unwrap()
    .apply(Select(0, 0))
    .apply(SetKind(CodeBlock("moonbit")))
    .snapshot().document
  a.dispatch_group([Select(0, 0), SetKind(CodeBlock("moonbit"))])
  assert_eq(a.view().snapshot.document, expected)
  let b = Session::join(client_id=949UL, a.export_update()).unwrap()
  defer b.destroy()
  assert_eq(b.view().snapshot.document, expected)
  a.dispatch(SetKind(Paragraph))
  exchange(a, b)
  assert_true(
    a.view().snapshot.document.leaves()[0].runs.all(run => run.marks.is_empty()),
  )
  a.dispatch(Undo)
  exchange(a, b)
  assert_eq(a.view().snapshot.document, expected)
}

///|
test "code insertion cannot retain hidden inline typing marks" {
  let session = Session::new(client_id=947UL, initial=@core.Document::empty()).unwrap()
  defer session.destroy()
  session.dispatch_group([
    ToggleMark(Bold),
    SetKind(CodeBlock("text")),
    Insert("literal source"),
    SetKind(Paragraph),
  ])
  assert_eq(session.view().snapshot.document.leaves()[0].runs, [
    { text: "literal source", marks: [], },
  ])
}

///|
test "code survives moved ranges undo language changes and reload" {
  for moved in [false, true] {
    let a = Session::new(client_id=941UL, initial={
      blocks: [
        @core.Block::paragraph("code", ""),
        @core.Block::paragraph("after", "After"),
      ],
    }).unwrap()
    defer a.destroy()
    if moved {
      a.dispatch(MoveBlock("after", "code", false))
    }
    let at = a.view().snapshot.document.offset_of({ block: "code", offset: 0, })
    a.dispatch_group([
      Select(at, at),
      SetKind(CodeBlock("moonbit")),
      Insert("fn main {\n\tprintln(\"中文😀\")  \n}\n\n"),
    ])
    let initial = a.view().snapshot.document
    let b = Session::join(client_id=942UL, a.export_update()).unwrap()
    defer b.destroy()
    assert_eq(b.view().snapshot.document, initial)
    assert_eq(a.required_schema(), 5)
    a.dispatch_group([Select(at + 10, at + 10), Insert("\n")])
    exchange(a, b)
    assert_eq(a.view().snapshot.document.leaves().length(), 2)
    assert_eq(a.view().snapshot.document.validate(), None)
    a.dispatch(Undo)
    exchange(a, b)
    assert_eq(a.view().snapshot.document, initial)
    a.dispatch_group([Select(at, at), SetKind(CodeBlock("javascript"))])
    exchange(a, b)
    a.dispatch(Undo)
    exchange(a, b)
    assert_eq(a.view().snapshot.document, initial)
    a.dispatch_group([Select(at, at), SetKind(Paragraph)])
    exchange(a, b)
    assert_eq(a.view().snapshot.document.validate(), None)
    a.dispatch(Undo)
    exchange(a, b)
    assert_eq(a.view().snapshot.document, initial)
  }
}

///|
test "multiline code clipboard matches pure projection in shared ranges" {
  let a = Session::new(client_id=943UL, initial={
    blocks: [@core.Block::paragraph("a", "beforeAFTER")],
  }).unwrap()
  defer a.destroy()
  let fragment : @core.Fragment = {
    version: 1,
    open_start: false,
    open_end: false,
    blocks: [
      Text("x", CodeBlock("json"), [{ text: "{\n  \"n\": 42\n}\n", marks: [], }]),
      @core.Block::paragraph("y", "After code"),
    ],
  }
  let before = a.view().snapshot.document
  let expected = @core.State::new(before, prefix="943")
    .unwrap()
    .apply(Select(6, 6))
    .apply(PasteFragment(fragment))
    .snapshot().document
  a.dispatch_group([Select(6, 6), PasteFragment(fragment)])
  assert_eq(a.view().snapshot.document, expected)
  assert_eq(a.view().snapshot.document.validate(), None)
  let b = Session::join(client_id=944UL, a.export_update()).unwrap()
  defer b.destroy()
  assert_eq(b.view().snapshot.document, expected)
  a.dispatch(Undo)
  exchange(a, b)
  assert_eq(a.view().snapshot.document, before)
}

///|
test "code filenames converge independently from concurrent language and source edits" {
  let initial : @core.Document = {
    blocks: [
      Text("code", CodeBlock("moonbit"), [
        { text: "let test = \"中文😀\"\n", marks: [], },
      ]),
      @core.Block::paragraph("next", "After"),
    ],
  }
  let a = Session::new(client_id=947UL, initial~).unwrap()
  defer a.destroy()
  let b = Session::join(client_id=948UL, a.export_update()).unwrap()
  defer b.destroy()
  a.dispatch(RenameCodeBlock("code", "例子.mbt"))
  b.dispatch(SetKind(CodeBlock("typescript")))
  b.dispatch(Insert("// Peer\n"))
  exchange(a, b)
  let named = a.view().snapshot.document
  assert_eq(named, b.view().snapshot.document)
  assert_eq(named.leaves()[0].kind, NamedCodeBlock("typescript", "例子.mbt"))
  assert_true(named.leaves()[0].text.has_prefix("// Peer\n"))
  assert_eq(a.required_schema(), 5)
  let restored = Session::join(client_id=949UL, a.export_update()).unwrap()
  defer restored.destroy()
  assert_eq(restored.view().snapshot.document, named)
  a.dispatch(DuplicateBlock("code"))
  assert_eq(a.view().snapshot.document.leaves()[1].kind, named.leaves()[0].kind)
  a.dispatch(Undo)
  a.dispatch(Undo)
  assert_eq(
    a.view().snapshot.document.leaves()[0].kind,
    CodeBlock("typescript"),
  )
  a.dispatch(Redo)
  assert_eq(a.view().snapshot.document, named)
  a.dispatch(RenameCodeBlock("code", "invalid\nfilename"))
  assert_eq(a.view().snapshot.document, named)
  a.dispatch(RenameCodeBlock("code", ""))
  assert_eq(
    a.view().snapshot.document.leaves()[0].kind,
    CodeBlock("typescript"),
  )
}

///|
test "code height persists and merges independently of language, source, and the limit" {
  let initial : @core.Document = {
    blocks: [
      Text("code", CodeBlock("moonbit"), [{ text: "let x = 1", marks: [], }]),
    ],
  }
  let a = Session::new(client_id=950UL, initial~).unwrap()
  defer a.destroy()
  let b = Session::join(client_id=951UL, a.export_update()).unwrap()
  defer b.destroy()
  a.dispatch(ResizeCodeBlock("code", Some(440)))
  assert_eq(a.view().snapshot.document, initial)
  a.dispatch(ToggleCodeHeightLimit("code"))
  exchange(a, b)
  a.dispatch(ResizeCodeBlock("code", Some(440)))
  b.dispatch(SetKind(CodeBlock("javascript")))
  b.dispatch(RenameCodeBlock("code", "example.js"))
  b.dispatch(Insert("// Peer\n"))
  exchange(a, b)
  assert_eq(a.view().snapshot.document, b.view().snapshot.document)
  assert_eq(
    a.view().snapshot.document.leaves()[0].kind,
    CodeBlockWithHeight("javascript", "example.js", {
      limited: true,
      pixels: Some(440),
    }),
  )

  a.dispatch(ToggleCodeHeightLimit("code"))
  b.dispatch(ResizeCodeBlock("code", Some(380)))
  exchange(a, b)
  let disabled = a.view().snapshot.document
  assert_eq(disabled, b.view().snapshot.document)
  assert_eq(disabled.leaves()[0].kind.code_height(), {
    limited: false,
    pixels: Some(380),
  })
  assert_eq(disabled.leaves()[0].text, "// Peer\nlet x = 1")
  assert_eq(a.required_schema(), 5)

  let reopened = Session::join(client_id=952UL, a.export_update()).unwrap()
  defer reopened.destroy()
  assert_eq(reopened.view().snapshot.document, disabled)
  reopened.dispatch(ToggleCodeHeightLimit("code"))
  let manual = reopened.view().snapshot.document
  assert_eq(manual.leaves()[0].kind.code_height(), {
    limited: true,
    pixels: Some(380),
  })
  reopened.dispatch(SetReadOnly(true))
  reopened.dispatch(ResizeCodeBlock("code", None))
  reopened.dispatch(ToggleCodeHeightLimit("code"))
  assert_eq(reopened.view().snapshot.document, manual)
  reopened.dispatch(SetReadOnly(false))
  reopened.dispatch(ResizeCodeBlock("code", Some(0)))
  assert_eq(reopened.view().snapshot.document, manual)
  reopened.dispatch(ResizeCodeBlock("code", None))
  assert_eq(reopened.view().snapshot.document.leaves()[0].kind.code_height(), {
    limited: true,
    pixels: None,
  })
  reopened.dispatch(Undo)
  assert_eq(reopened.view().snapshot.document, manual)
}

///|
test "code display settings persist independently and only affect their own block" {
  let initial : @core.Document = {
    blocks: [
      Text("code", CodeBlock("moonbit"), [{ text: "let x = 1", marks: [], }]),
      Text("other", CodeBlock("text"), []),
    ],
  }
  let a = Session::new(client_id=953UL, initial~).unwrap()
  defer a.destroy()
  let b = Session::join(client_id=954UL, a.export_update()).unwrap()
  defer b.destroy()
  assert_eq(b.view().snapshot.document.leaves()[0].kind.code_display(), {
    word_wrap: false,
    line_numbers: true,
    bracket_matching: true,
  })

  a.dispatch(ToggleCodeWordWrap("code"))
  b.dispatch(ToggleCodeLineNumbers("code"))
  b.dispatch(ToggleCodeBracketMatching("code"))
  b.dispatch(RenameCodeBlock("code", "example.js"))
  exchange(a, b)
  a.dispatch(SetKind(CodeBlock("javascript")))
  a.dispatch(ToggleCodeHeightLimit("code"))
  exchange(a, b)
  let saved = a.view().snapshot.document
  let kind = saved.leaves()[0].kind
  assert_eq(saved, b.view().snapshot.document)
  assert_eq(kind.code_language(), Some("javascript"))
  assert_eq(kind.code_filename(), "example.js")
  assert_eq(kind.code_display(), {
    word_wrap: true,
    line_numbers: false,
    bracket_matching: false,
  })
  assert_true(kind.code_height().limited)
  assert_eq(saved.leaves()[0].text, "let x = 1")
  assert_eq(saved.leaves()[1].kind, CodeBlock("text"))
  assert_eq(a.required_schema(), 5)

  let reopened = Session::join(client_id=955UL, a.export_update()).unwrap()
  defer reopened.destroy()
  assert_eq(reopened.view().snapshot.document, saved)
  reopened.dispatch(SetReadOnly(true))
  reopened.dispatch(ToggleCodeWordWrap("code"))
  reopened.dispatch(ToggleCodeLineNumbers("code"))
  reopened.dispatch(ToggleCodeBracketMatching("code"))
  assert_eq(reopened.view().snapshot.document, saved)
  reopened.dispatch(SetReadOnly(false))
  reopened.dispatch(ToggleCodeLineNumbers("code"))
  assert_true(
    reopened.view().snapshot.document.leaves()[0].kind.code_display().line_numbers,
  )
  reopened.dispatch(Undo)
  assert_eq(reopened.view().snapshot.document, saved)
}

///|
test "concurrent code edits language and move converge without losing Unicode" {
  let a = Session::new(client_id=945UL, initial={
    blocks: [
      Text("a", CodeBlock("typescript"), [
        { text: "const x = \"😀\";\n", marks: [], },
      ]),
      @core.Block::paragraph("b", "After"),
    ],
  }).unwrap()
  defer a.destroy()
  let b = Session::join(client_id=946UL, a.export_update()).unwrap()
  defer b.destroy()
  a.dispatch_group([Select(0, 0), Insert("// local\n")])
  b.dispatch_group([
    Select(0, 0),
    SetKind(CodeBlock("javascript")),
    MoveBlock("b", "a", false),
  ])
  exchange(a, b)
  assert_eq(a.view().snapshot.document, b.view().snapshot.document)
  assert_true(a.view().snapshot.document.plain_text().contains("😀"))
  assert_true(a.view().snapshot.document.plain_text().contains("// local"))
  a.dispatch(Undo)
  exchange(a, b)
  assert_false(a.view().snapshot.document.plain_text().contains("// local"))
  assert_true(a.view().snapshot.document.plain_text().contains("😀"))
}

///|
test "Mermaid geometry survives sync without entering text history" {
  let source = "flowchart TD\nA --> B"
  let initial : @core.Document = {
    blocks: [
      Text("diagram", CodeBlock("mermaid"), [{ text: source, marks: [], }]),
    ],
  }
  let writer = Session::new(client_id=1947UL, initial~).unwrap()
  defer writer.destroy()
  let reader = Session::join(
    client_id=1948UL,
    writer.export_update(),
    read_only=true,
  ).unwrap()
  defer reader.destroy()
  let before = writer.state_vector()
  assert_false(
    writer.record_mermaid_geometry("diagram", "old source", 320, 200),
  )
  assert_false(writer.record_mermaid_geometry("diagram", source, 0, 200))
  assert_eq(writer.state_vector(), before)
  assert_false(writer.record_mermaid_geometry("diagram", source, 320, 200))
  assert_false(writer.view().can_undo)
  assert_eq(writer.view().snapshot.document, initial)
  reader.receive(writer.diff(before).unwrap()).unwrap()
  assert_eq(reader.view().mermaid_sizes.get("diagram"), Some((320, 200)))
  let saved = writer.state_vector()
  assert_true(reader.record_mermaid_geometry("diagram", source, 640, 400))
  assert_true(writer.record_mermaid_geometry("diagram", source, 640, 400))
  assert_eq(writer.state_vector(), saved)
  assert_eq(reader.state_vector(), saved)
  writer.dispatch(Select(source.length(), source.length()))
  writer.dispatch(Insert("\nB --> C"))
  assert_eq(writer.view().mermaid_sizes.get("diagram"), Some((320, 200)))
  reader.receive(writer.diff(saved).unwrap()).unwrap()
  let before_render = reader.state_vector()
  assert_false(
    reader.record_mermaid_geometry("diagram", source + "\nB --> C", 320, 400),
  )
  assert_eq(reader.state_vector(), before_render)
  assert_false(
    writer.record_mermaid_geometry("diagram", source + "\nB --> C", 320, 400),
  )
  let reopened = Session::join(client_id=1949UL, writer.export_update()).unwrap()
  defer reopened.destroy()
  assert_eq(reopened.view().mermaid_sizes.get("diagram"), Some((320, 400)))
  writer.dispatch(Undo)
  assert_eq(writer.view().snapshot.document, initial)
}
