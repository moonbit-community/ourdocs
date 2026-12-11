///|
fn type_markdown(text : String, state? : State) -> State {
  let mut result = state.unwrap_or(State::new(Document::empty()).unwrap())
  for ch in text {
    result = result.apply(Insert(ch.to_string()))
  }
  result
}

///|
test "Markdown image syntax and escaped link separators remain literal" {
  for
    source in [
      "![alt](https://example.com/image.png)", "[label\\](https://example.com)",
      "[label](https://example.com\\)",
    ] {
    assert_eq(type_markdown(source).snapshot().document.plain_text(), source)
  }
}

///|
test "Markdown block prefixes inside inline code remain literal" {
  for
    (prefix, trigger) in [
      ("#", " "),
      (">", " "),
      ("-", " "),
      ("```js", "\n"),
      ("---", " "),
    ] {
    let doc : Document = {
      blocks: [Text("p", Paragraph, [{ text: prefix, marks: [Code], }])],
    }
    let next = State::new(doc)
      .unwrap()
      .apply(Select(prefix.length(), prefix.length()))
      .apply(Insert(trigger))
      .snapshot().document
    assert_eq(next.leaves()[0].kind, Paragraph)
    assert_true(next.plain_text().has_prefix(prefix))
  }
}

///|
test "Markdown rules stay bounded at quote depth and large inline prefixes" {
  let mut blocks : Array[Block] = [Block::paragraph("p", ">")]
  for i in 0..<32 {
    blocks = [Quote("q\{i}", blocks)]
  }
  let initial : Document = { blocks, }
  assert_eq(initial.validate(), None)
  let next = State::new(initial)
    .unwrap()
    .apply(Select(1, 1))
    .apply(Insert(" "))
    .snapshot().document
  assert_eq(next.validate(), None)
  assert_eq(next.leaves()[0].text, "> ")
  let long : Document = {
    blocks: [Block::paragraph("p", "x".repeat(5000) + " **word*")],
  }
  let at = long.plain_text().length()
  let next = State::new(long).unwrap().apply(InputText(at, at, "*")).snapshot().document
  assert_eq(next.leaves()[0].text, "x".repeat(5000) + " word")
  assert_eq(next.leaves()[0].runs.last().unwrap().marks, [Bold])
}

///|
test "Markdown formatting after an atomic block uses logical document offsets" {
  let initial : Document = {
    blocks: [Text("d", Divider, []), Block::paragraph("p", "")],
  }
  let next = type_markdown(
    "**bold**",
    state=State::new(initial).unwrap().apply(Select(2, 2)),
  ).snapshot()
  assert_eq(next.document.leaves()[1].runs, [{ text: "bold", marks: [Bold], }])
  assert_eq(next.selection.focus, { block: "p", offset: 4, })
  assert_eq(next.document.leaves()[0].kind, Divider)
}

///|
test "Markdown inline completion preserves nested marks and unrelated suffixes" {
  let next = type_markdown("**bold *italic* bold**").snapshot().document.leaves()[0]
  assert_eq(next.text, "bold italic bold")
  assert_true(
    next.runs.any(run => run.text == "italic" && run.marks == [Bold, Italic]),
  )
  let doc : Document = {
    blocks: [Text("p", Paragraph, [{ text: "**bold* after", marks: [], }])],
  }
  let next = State::new(doc).unwrap().apply(InputText(7, 7, "*")).snapshot()
  assert_eq(next.document.leaves()[0].runs, [
    { text: "bold", marks: [Bold], },
    { text: " after", marks: [], },
  ])
  assert_eq(next.selection.focus.offset, 4)
}

///|
test "two backticks open empty inline code away from line starts" {
  let doc = { blocks: [Block::paragraph("p", "中文😀 suffix")], }
  let at = "中文😀".length()
  let before = State::new(doc).unwrap().apply(Select(at, at))
  let opened = type_markdown("``", state=before)
  assert_eq(opened.snapshot().document, doc)
  assert_eq(opened.empty_inline_code_points(), [{ block: "p", offset: at, }])
  assert_true(opened.empty_inline_code_side() is Some(Inside))
  assert_eq(opened.apply(Insert("x")).snapshot().document.leaves()[0].runs, [
    { text: "中文😀", marks: [], },
    { text: "x", marks: [Code], },
    { text: " suffix", marks: [], },
  ])
  for source in ["``", "text\u2028``", "text\\``"] {
    let literal = type_markdown(source)
    assert_eq(literal.snapshot().document.plain_text(), source)
    assert_eq(literal.empty_inline_code_points(), [])
  }
  let pasted = before.apply(PasteText("``"))
  assert_eq(pasted.snapshot().document.plain_text(), "中文😀`` suffix")
  assert_eq(pasted.empty_inline_code_points(), [])
  let linked = {
    blocks: [
      Text("p", Paragraph, [
        { text: "a`b", marks: [Link("https://example.com")], },
      ]),
    ],
  }
  let literal = State::new(linked)
    .unwrap()
    .apply(Select(2, 2))
    .apply(Insert("`"))
  assert_eq(literal.snapshot().document.plain_text(), "a``b")
  assert_eq(literal.empty_inline_code_points(), [])
}

///|
test "Markdown block prefixes preserve identity suffix and ancestry" {
  for
    (prefix, kind) in [
      ("#", Heading(1)),
      ("##", Heading(2)),
      ("###", Heading(3)),
      ("####", Heading(4)),
      ("-", BulletedList),
      ("*", BulletedList),
      ("+", BulletedList),
      ("1.", NumberedList),
    ] {
    let state = type_markdown(prefix + " ").snapshot()
    assert_eq(state.document.leaves()[0].kind, kind)
    assert_eq(state.document.leaves()[0].text, "")
    assert_eq(state.document.leaves()[0].id, "b0")
    assert_eq(state.selection.focus.offset, 0)
    assert_eq(state.document.validate(), None)
  }
  let initial : Document = {
    blocks: [Quote("q", [Block::paragraph("p", "##suffix")])],
  }
  let next = State::new(initial)
    .unwrap()
    .apply(Select(2, 2))
    .apply(InputText(2, 2, " "))
    .snapshot()
  assert_eq(next.document.leaves()[0].text, "suffix")
  assert_eq(next.document.leaves()[0].kind, Heading(2))
  assert_eq(next.document.quote_paths()["p"], ["q"])
}

///|
test "Markdown heading prefixes change an existing heading level and keep rich text" {
  let runs = [{ text: "Keep 中文😀", marks: [Bold], }]
  for (prefix, level) in [("#", 1), ("##", 2), ("###", 3), ("####", 4)] {
    let original_level = if level == 4 { 1 } else { 4 }
    let original : Document = {
      blocks: [Quote("quote", [Text("heading", Heading(original_level), runs)])],
    }
    let changed = type_markdown(
      prefix + " ",
      state=State::new(original).unwrap(),
    ).snapshot()
    assert_eq(changed.document.blocks, [
      Quote("quote", [Text("heading", Heading(level), runs)]),
    ])
    let point = Point::{ block: "heading", offset: 0, }
    assert_eq(changed.selection, { anchor: point, focus: point, })
  }
  for prefix in ["##", "-", ">", "#####"] {
    let original = State::new({ blocks: [Text("heading", Heading(2), [])], }).unwrap()
    let leaf = type_markdown(prefix + " ", state=original).snapshot().document.leaves()[0]
    assert_eq(leaf.kind, Heading(2))
    assert_eq(leaf.text, prefix + " ")
  }
}

///|
test "Markdown quote adds one level and fences choose supported languages" {
  let quote = type_markdown("> ").snapshot().document
  assert_eq(quote.leaves()[0].text, "")
  assert_eq(quote.quote_paths()["b0"].length(), 1)
  let nested = type_markdown("> ", state=State::new(quote).unwrap()).snapshot().document
  assert_eq(nested.quote_paths()["b0"].length(), 2)
  for
    (name, language) in [
      ("", "text"),
      ("moonbit", "moonbit"),
      ("mbt", "moonbit"),
      ("js", "javascript"),
      ("typescript", "typescript"),
      ("py", "python"),
      ("json", "json"),
      ("sh", "bash"),
    ] {
    let state = type_markdown("```" + name + "\n").snapshot()
    assert_eq(state.document.leaves().length(), 1)
    assert_eq(state.document.leaves()[0].kind, CodeBlock(language))
    assert_eq(state.document.leaves()[0].text, "")
    assert_eq(state.selection.focus.offset, 0)
  }
  let unknown = type_markdown("```unknown\n").snapshot().document
  assert_eq(unknown.leaves()[0].kind, Paragraph)
  assert_eq(unknown.leaves()[0].text, "```unknown")
}

///|
test "Markdown inline completion keeps Unicode and restores plain typing marks" {
  for
    (source, plain, mark) in [
      ("**bold**", "bold", Bold),
      ("__bold__", "bold", Bold),
      ("*emphasis*", "emphasis", Italic),
      ("_emphasis_", "emphasis", Italic),
      ("~~removed~~", "removed", Strikethrough),
      ("`中文😀`", "中文😀", Code),
      (
        "[文字😀](https://example.com)",
        "文字😀",
        Link("https://example.com"),
      ),
    ] {
    let state = type_markdown(source)
    let snapshot = state.snapshot()
    assert_eq(snapshot.document.leaves()[0].text, plain)
    assert_eq(snapshot.document.leaves()[0].runs, [
      { text: plain, marks: [mark], },
    ])
    assert_eq(snapshot.selection.focus.offset, plain.length())
    assert_eq(snapshot.marks, [])
    let after = state.apply(Insert("x")).snapshot()
    assert_eq(after.document.leaves()[0].runs.last().unwrap().marks, [])
  }
}

///|
test "Markdown input stages separate the complete source from conversion" {
  let prefix = type_markdown("**bold*")
  let stages = prefix.input_steps(Insert("*"))
  assert_eq(stages.length(), 2)
  assert_eq(stages[0].snapshot().document.plain_text(), "**bold**")
  assert_eq(stages[1].snapshot().document.plain_text(), "bold")
  let heading = type_markdown("##").input_steps(Insert(" "))
  assert_eq(heading[0].snapshot().document.plain_text(), "## ")
  assert_eq(heading[1].snapshot().document.leaves()[0].kind, Heading(2))
  let formula = type_markdown("$x^2").input_steps(Insert("$"))
  assert_eq(formula.length(), 2)
  assert_eq(formula[0].snapshot().document.plain_text(), "$x^2$")
  assert_true(
    formula[1].snapshot().document.leaves()[0].runs
    is [{ text: "x^2", marks: [Math(_)], }],
  )
}

///|
test "Inline math keeps TeX syntax and separate neighboring occurrences" {
  let state = type_markdown("公式$\\text{*x*}_i$$y$")
  let leaf = state.snapshot().document.leaves()[0]
  assert_eq(leaf.text, "公式\\text{*x*}_iy")
  assert_eq(inline_math_spans(leaf.runs), [(2, 14), (14, 15)])
  let after = state.apply(Select(15, 15)).apply(Insert("!")).snapshot()
  assert_eq(after.document.leaves()[0].runs.last().unwrap().marks, [])
  for source in ["$$x$$", "$ x$", "$x $", "\\$x$"] {
    assert_eq(type_markdown(source).snapshot().document.plain_text(), source)
  }
}

///|
test "Markdown rules exclude paste replacement code composition escapes and malformed syntax" {
  let initial = State::new(Document::empty()).unwrap()
  for source in ["**bold**", "$x^2$", "$$x^2$$", "# ", "> ", "```js\n", "--- "] {
    let pasted = initial.apply(PasteText(source)).snapshot().document
    assert_eq(pasted.leaves()[0].kind, Paragraph)
    assert_eq(pasted.plain_text(), source)
  }
  let replaced = initial.apply(Replace(0, 0, "# ")).snapshot().document
  assert_eq(replaced.leaves()[0].kind, Paragraph)
  for
    source in [
      "**", "** bold**", "**bold **", "snake_case_name", "a*b*", "\\*literal*", "**literal\\**",
      "[text](javascript:alert)", "[text](https://bad url)", "**one\u2028two**",
    ] {
    assert_eq(type_markdown(source).snapshot().document.plain_text(), source)
  }
  let code = type_markdown(
      "**literal**",
      state=initial.apply(SetKind(CodeBlock("text"))),
    ).snapshot().document
  assert_eq(code.leaves()[0].text, "**literal**")
  let composing = type_markdown(
      "**literal**",
      state=initial.apply(BeginComposition),
    ).snapshot().document
  assert_eq(composing.leaves()[0].text, "**literal**")
  assert_eq(
    type_markdown("# ", state=initial.apply(SetReadOnly(true))).snapshot(),
    initial.snapshot(),
  )
}
