///|
test "document Markdown round trip retains native block structure" {
  let source =
    #|# Release notes
    #|
    #|A **bold and *italic*** paragraph with ~~obsolete~~, $x^2$, [a reference][ref] and 喵 🚀.
    #|
    #|- Parent
    #|  1. Child
    #|  2. Also child
    #|- [x] Checked
    #|  - [ ] Pending
    #|
    #|> Quoted
    #|
    #|~~~javascript
    #|  const value = 1;
    #|
    #|~~~
    #|
    #|| Item | State |
    #|| :--- | ---: |
    #|| Widgets | Ready |
    #|
    #|---
    #|
    #|[ref]: https://example.com/guide?q=1
  let first = import_markdown(@utf8.encode(source), _ => None)
  assert_true(first.warnings.is_empty())
  let leaves = first.document.leaves()
  assert_eq(leaves[0].kind, @core.Heading(1))
  assert_true(
    leaves[1].runs.any(run => {
      run.text == "obsolete" && run.marks.contains(@core.Strikethrough)
    }),
  )
  assert_true(
    leaves[1].runs.any(run => {
      run.text == "x^2" && run.marks.any(mark => mark is Math(_))
    }),
  )
  assert_eq(leaves[2].kind, @core.BulletedList)
  assert_eq(leaves[3].kind, @core.NestedList(true, 1))
  assert_eq(leaves[5].kind, @core.Todo(true, 0))
  assert_eq(leaves[6].kind, @core.Todo(false, 1))
  assert_eq(leaves[8].kind, @core.CodeBlock("javascript"))
  assert_eq(leaves[8].text, "  const value = 1;\n")
  let exported = export_markdown(first.document, _ => (None, ""))
  assert_true(exported.markdown.contains("~~obsolete~~"))
  assert_true(exported.markdown.contains("$x^2$"))
  let second = import_markdown(@utf8.encode(exported.markdown), _ => None)
  assert_eq(
    second.document.leaves().map(leaf => (leaf.kind, leaf.text)),
    leaves.map(leaf => (leaf.kind, leaf.text)),
  )
  assert_eq(
    second.document.leaves().map(leaf => leaf.runs),
    leaves.map(leaf => leaf.runs),
  )
  assert_eq(
    export_markdown(second.document, _ => (None, "")).markdown,
    exported.markdown,
  )
  assert_true(exported.warnings.is_empty())
}

///|
test "Adjacent formulas and display math round trip" {
  let source =
    #|Before \(x\)\(y\) after.
    #|
    #|$$
    #|y^2
    #|+ z
    #|$$
    #|
    #|```math
    #|\frac{a}{b}
    #|```
  let imported = import_markdown(@utf8.encode(source), _ => None)
  let leaves = imported.document.leaves()
  assert_eq(@core.inline_math_spans(leaves[0].runs), [(7, 8), (8, 9)])
  assert_eq(leaves[1].kind, @core.MathBlock("y^2\n+ z"))
  assert_eq(leaves[2].kind, @core.MathBlock("\\frac{a}{b}"))
  assert_true(imported.warnings.is_empty())
  let exported = export_markdown(imported.document, _ => (None, ""))
  let restored = import_markdown(@utf8.encode(exported.markdown), _ => None)
  assert_eq(restored.document.leaves()[0].runs, leaves[0].runs)
  assert_eq(restored.document.leaves()[1].kind, leaves[1].kind)
  assert_eq(restored.document.leaves()[2].kind, leaves[2].kind)
}

///|
test "Markdown image resolution and HTML conversion only use local package files" {
  let document =
    #|Before ![diagram](assets/sketch%20one.png) after.
    #|
    #|![Remote](https://example.com/image.png)
    #|
    #|![Missing](assets/missing.png)
    #|
    #|<em>tagged</em>
  let archive = write_package("Notes/Plan.md", @utf8.encode(document), [
    ("Notes/assets/sketch one.png", b"original image bytes"),
  ])
  let content = read_package("Plan.zip", archive)
  let imported = import_markdown(content.markdown, path => {
    guard content.resolve(path) is Some((_, bytes)) else { return None }
    assert_eq(bytes.to_owned(), b"original image bytes") catch {
      _ => abort("Bad ZIP entry bytes")
    }
    Some(@core.ImageAttributes::new("att-" + "a".repeat(32), ""))
  })
  let leaves = imported.document.leaves()
  assert_true(leaves[1].kind is Image({ alt: "diagram", .. }))
  assert_eq(leaves[3].runs[0].marks, [
    @core.Link("https://example.com/image.png"),
  ])
  assert_eq(leaves[4].text, "Missing [missing.png]")
  assert_eq(leaves[5].text, "<em>tagged</em>")
  assert_eq(imported.warnings.map(warning => warning.code), [
    "external_image", "missing_image", "html",
  ])
  assert_eq(content.resolve("../assets/sketch%20one.png"), None)
}

///|
test "Markdown transfer normalizes code aliases and preserves source" {
  let cases = [
    ("Rust", "rust"),
    ("Go", "go"),
    ("Java", "java"),
    ("C", "c"),
    ("C++", "cpp"),
    ("C#", "csharp"),
    ("rb", "ruby"),
    ("PHP", "php"),
    ("OCaml", "ocaml"),
    ("WAT", "wat"),
    ("Makefile", "make"),
    ("Assembly", "asm"),
    ("lisp", "commonlisp"),
    ("Scheme", "scheme"),
    ("unsupported-example", "text"),
  ]
  let source = "  exact source 😀\n\tindent"
  let markdown = cases
    .map(pair => "```" + pair.0 + "\n" + source + "\n```\n\n")
    .join("")
  let imported = import_markdown(@utf8.encode(markdown), _ => None)
  assert_eq(imported.warnings.map(warning => warning.code), ["code_language"])
  let expected = cases.map(pair => (@core.CodeBlock(pair.1), source))
  assert_eq(
    imported.document.leaves().map(leaf => (leaf.kind, leaf.text)),
    expected,
  )
  let exported = export_markdown(imported.document, _ => (None, ""))
  let round_trip = import_markdown(@utf8.encode(exported.markdown), _ => None)
  assert_true(round_trip.warnings.is_empty())
  assert_eq(
    round_trip.document.leaves().map(leaf => (leaf.kind, leaf.text)),
    expected,
  )
}

///|
test "unsafe and ambiguous archive paths fail before importing content" {
  for
    files in [
      [("../outside.png", b"unsafe")],
      [("second.md", b"another document")],
      [("assets\\picture.png", b"unsafe")],
    ] {
    let archive = write_package("Doc.md", b"# A document", files)
    let invalid = try {
      let _ = read_package("Invalid.zip", archive)
      false
    } catch {
      InvalidArchive => true
      error => raise error
    }
    assert_true(invalid)
  }
}

///|
test "adjacent inline marks and literal link entities keep their content" {
  let document : @core.Document = {
    blocks: [
      Text("block", Paragraph, [
        { text: "bold", marks: [Bold], },
        { text: "italic", marks: [Italic], },
        { text: " and ", marks: [], },
        { text: "link", marks: [Link("https://example.com/?text=&copy;")], },
      ]),
    ],
  }
  let exported = export_markdown(document, _ => (None, ""))
  let imported = import_markdown(@utf8.encode(exported.markdown), _ => None)
  assert_eq(imported.document.leaves()[0].runs, document.leaves()[0].runs)
}

///|
test "Markdown import stops excessive container prefixes before parsing" {
  let rejected = try {
    let _ = import_markdown(@utf8.encode("> ".repeat(1000) + "Nested"), _ => {
      None
    })
    false
  } catch {
    TooLarge => true
    error => raise error
  }
  assert_true(rejected)
}
