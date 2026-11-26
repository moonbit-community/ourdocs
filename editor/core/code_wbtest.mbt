///|
test "code block retains LF whitespace Unicode and one identity" {
  let state = State::new(Document::empty())
    .unwrap()
    .apply(SetKind(CodeBlock("moonbit")))
    .apply(Insert("fn main {\n\tprintln(\"中文😀\")  \n}\n\n"))
  let snapshot = state.snapshot()
  assert_eq(snapshot.document.leaves().length(), 1)
  assert_eq(snapshot.document.leaves()[0].id, "b0")
  assert_eq(
    snapshot.document.leaves()[0].text,
    "fn main {\n\tprintln(\"中文😀\")  \n}\n\n",
  )
  assert_eq(snapshot.document.validate(), None)
  assert_eq(state.apply(ToggleMark(Bold)).snapshot(), snapshot)
  let plain = state.apply(SetKind(Paragraph)).snapshot().document
  assert_eq(plain.leaves()[0].kind, Paragraph)
  assert_false(plain.leaves()[0].text.contains("\n"))
  assert_eq(plain.validate(), None)
}

///|
test "code Enter indentation Tab outdent and exit" {
  let initial = State::new(Document::empty())
    .unwrap()
    .apply(SetKind(CodeBlock("javascript")))
    .apply(Insert("  const x = 1"))
  let split = initial.apply(Insert("\n"))
  assert_eq(split.snapshot().document.plain_text(), "  const x = 1\n  ")
  assert_eq(split.snapshot().document.leaves().length(), 1)
  let indented = split.apply(IndentCode(false))
  assert_eq(indented.snapshot().document.plain_text(), "  const x = 1\n    ")
  let outdent = indented.apply(IndentCode(true))
  assert_eq(outdent.snapshot().document.plain_text(), "  const x = 1\n  ")
  let all = outdent
    .apply(Select(0, outdent.snapshot().document.plain_text().length()))
    .apply(IndentCode(false))
  assert_eq(all.snapshot().document.plain_text(), "    const x = 1\n    ")
  let exit = all.apply(ExitCode).snapshot()
  assert_eq(exit.document.leaves().length(), 2)
  assert_eq(exit.document.leaves()[0].kind, CodeBlock("javascript"))
  assert_eq(exit.document.leaves()[1].kind, Paragraph)
  assert_eq(exit.selection.focus.block, exit.document.leaves()[1].id)
}

///|
test "code clipboard fragment keeps embedded LF separate from block markers" {
  let fragment = clip([
    Text("code", CodeBlock("json"), [
      { text: "{\n  \"n\": 42\n}\n", marks: [], },
    ]),
    Block::paragraph("p", "After"),
  ])
  let state = State::new(Document::empty())
    .unwrap()
    .apply(PasteFragment(fragment))
  assert_eq(state.snapshot().document.leaves().length(), 2)
  assert_eq(state.snapshot().document.leaves()[0].kind, CodeBlock("json"))
  assert_eq(state.snapshot().document.leaves()[0].text, "{\n  \"n\": 42\n}\n")
  assert_eq(state.snapshot().document.validate(), None)
  assert_true(fragment.html().contains("<pre><code class=\"language-json\">"))
  let code = State::new(Document::empty())
    .unwrap()
    .apply(SetKind(CodeBlock("text")))
    .apply(PasteFragment(fragment))
  assert_eq(code.snapshot().document.leaves().length(), 1)
  assert_true(code.snapshot().document.plain_text().contains("After"))
}

///|
test "partial code clipboard uses soft lines in prose and literal source in code" {
  let fragment = clip(
    [Text("c", CodeBlock("javascript"), [{ text: "a\nb\n", marks: [], }])],
    open_start=true,
    open_end=true,
  )
  let prose = State::new(Document::empty())
    .unwrap()
    .apply(PasteFragment(fragment))
    .snapshot().document
  assert_eq(prose.validate(), None)
  assert_eq(prose.leaves()[0].text, "a\u2028b\u2028")
  let code = State::new(Document::empty())
    .unwrap()
    .apply(SetKind(CodeBlock("text")))
    .apply(PasteFragment(fragment))
    .snapshot().document
  assert_eq(code.leaves()[0].text, "a\nb\n")
}

///|
test "cross-block selections close code edges and preserve prose offsets" {
  let source = "fn main {\n  println(42)\n}"
  let doc : Document = {
    blocks: [
      Block::paragraph("before", "Before"),
      Text("code", CodeBlock("moonbit"), [{ text: source, marks: [], }]),
      Text("after", Paragraph, [{ text: "After", marks: [Bold], }]),
    ],
  }
  let state = State::new(doc).unwrap()
  guard doc.leaves() is [_, code, after] else { fail("Missing fixture blocks") }
  let forward = state.apply(Select(2, code.start + 3)).snapshot()
  assert_eq(forward.selection.anchor, { block: "before", offset: 2, })
  assert_eq(forward.selection.focus, { block: "code", offset: source.length(), })
  let fragment = forward.fragment().unwrap()
  assert_true(fragment.open_start)
  assert_false(fragment.open_end)
  assert_true(fragment.blocks[1] is Text(_, CodeBlock("moonbit"), _))
  assert_eq(fragment.plain_text(), "fore\n" + source)

  let reverse = state.apply(Select(after.start + 2, code.start + 3))
  assert_eq(reverse.snapshot().selection.anchor, { block: "after", offset: 2, })
  assert_eq(reverse.snapshot().selection.focus, { block: "code", offset: 0, })
  let surviving = reverse.apply(Backspace).snapshot().document.leaves()
  assert_eq(surviving.length(), 2)
  assert_eq(surviving[1].kind, Paragraph)
  assert_eq(surviving[1].runs, [{ text: "ter", marks: [Bold], }])

  let within = state.apply(Select(code.start + 1, code.start + 3)).snapshot()
  assert_eq(within.selection.anchor, { block: "code", offset: 1, })
  assert_eq(within.selection.focus, { block: "code", offset: 3, })
}

///|
test "historical code display options default to matching brackets" {
  let display : CodeDisplay = @json.from_json({
    "word_wrap": true,
    "line_numbers": false,
  })
  assert_eq(display, {
    word_wrap: true,
    line_numbers: false,
    bracket_matching: true,
  })
}

///|
test "the expanded language catalog preserves existing IDs and common aliases" {
  assert_true(code_languages.length() >= 154)
  for language in legacy_code_languages {
    assert_eq(normalize_code_language(language), Some(language))
  }
  for
    (label, canonical) in [
      (" C++ ", "cpp"),
      ("LISP", "commonlisp"),
      ("scm", "scheme"),
      ("webassembly", "wat"),
      ("gas", "asm"),
      ("yml", "yaml"),
      ("kt", "kotlin"),
      ("ps1", "powershell"),
      ("tf", "terraform"),
    ] {
    assert_eq(normalize_code_language(label), Some(canonical))
  }
  assert_eq(normalize_code_language("ourdocs-unknown-language"), None)
}
