///|
fn clip(
  blocks : Array[Block],
  open_start~ : Bool = false,
  open_end~ : Bool = false,
) -> Fragment {
  { version: 1, blocks, open_start, open_end, }
}

///|
test "clipboard slices UTF16 runs and rekeys only selected nested content" {
  let doc : Document = {
    blocks: [
      Text("a", NumberedList, [{ text: "Parent", marks: [Bold], }]),
      Text("b", NestedList(true, 1), [
        {
          text: "子项 👩🏽‍💻 end",
          marks: [Italic, Link("https://example.org")],
        },
      ]),
      Text("c", NestedList(false, 2), [{ text: "Deep", marks: [], }]),
      Text("d", NumberedList, [{ text: "Other", marks: [], }]),
    ],
  }
  let state = State::new(doc).unwrap()
  let copied = state
    .apply(Select(7, 7 + doc.leaves()[1].text.length() + 1 + 4))
    .snapshot()
    .fragment()
    .unwrap()
  let copy : Document = { blocks: copied.blocks, }
  assert_eq(copy.leaves().map(leaf => leaf.kind), [
    NumberedList,
    NestedList(false, 1),
  ])
  assert_eq(copy.leaves().map(leaf => leaf.id), ["clip:0", "clip:1"])
  assert_eq(copy.leaves()[0].runs[0].marks, [
    Italic,
    Link("https://example.org"),
  ])
  assert_false(copy.plain_text().contains("Parent"))
  assert_false(copy.plain_text().contains("Other"))
  assert_true(copied.validate())
  let partial = state.apply(Select(4, 1)).snapshot().fragment().unwrap()
  assert_true(partial.open_start)
  assert_true(partial.open_end)
  assert_eq(partial.plain_text(), "are")
  assert_eq(state.snapshot().fragment(), None)
}

///|
test "inline fragment preserves destination kind suffix marks and caret" {
  let initial : Document = {
    blocks: [
      Text("target", Heading(2), [{ text: "Hello world", marks: [Italic], }]),
    ],
  }
  let fragment = clip(
    [
      Text("source", NumberedList, [
        { text: "你好 👩🏽‍💻", marks: [Bold], },
      ]),
    ],
    open_start=true,
  )
  let state = State::new(initial)
    .unwrap()
    .apply(Select(6, 6))
    .apply(PasteFragment(fragment))
  let leaf = state.snapshot().document.leaves()[0]
  assert_eq(leaf.id, "target")
  assert_eq(leaf.kind, Heading(2))
  assert_eq(leaf.text, "Hello 你好 👩🏽‍💻world")
  assert_eq(leaf.runs.map(run => run.marks), [[Italic], [Bold], [Italic]])
  assert_eq(
    state.snapshot().selection.focus.offset,
    6 + "你好 👩🏽‍💻".length(),
  )
}

///|
test "closed blocks split destination text without losing rich prefixes and suffixes" {
  let state = State::new({
      blocks: [
        Text("a", Paragraph, [{ text: "beforeAFTER", marks: [Italic], }]),
        Block::paragraph("untouched", "stable"),
      ],
    })
    .unwrap()
    .apply(Select(6, 6))
    .apply(
      PasteFragment(
        clip([
          Text("source", NumberedList, [{ text: "One", marks: [Bold], }]),
          Text("child", NestedList(false, 1), [{ text: "Two", marks: [Code], }]),
        ]),
      ),
    )
  let doc = state.snapshot().document
  assert_eq(doc.plain_text(), "before\nOne\nTwo\nAFTER\nstable")
  assert_eq(doc.leaves().map(leaf => leaf.kind), [
    Paragraph,
    NumberedList,
    NestedList(false, 1),
    Paragraph,
    Paragraph,
  ])
  assert_eq(doc.leaves()[0].id, "a")
  assert_eq(doc.leaves().last().unwrap().id, "untouched")
  assert_eq(doc.leaves()[3].runs[0].marks, [Italic])
  assert_eq(state.snapshot().selection.focus.block, doc.leaves()[2].id)
  assert_eq(state.snapshot().selection.focus.offset, 3)
  assert_eq(doc.validate(), None)
}

///|
test "fragment replaces backward cross block selection and keeps both open edges" {
  let state = State::new({
      blocks: [
        Block::paragraph("a", "Alpha"),
        Block::paragraph("b", "Beta"),
        Block::paragraph("c", "Gamma"),
      ],
    })
    .unwrap()
    .apply(Select(13, 2))
    .apply(
      PasteFragment(
        clip(
          [
            Text("x", Paragraph, [{ text: "ONE", marks: [Bold], }]),
            Text("y", Paragraph, [{ text: "TWO", marks: [Code], }]),
          ],
          open_start=true,
          open_end=true,
        ),
      ),
    )
  let doc = state.snapshot().document
  assert_eq(doc.plain_text(), "AlONE\nTWOmma")
  assert_eq(doc.leaves()[0].id, "a")
  assert_eq(doc.leaves()[1].runs[0].marks, [Code])
  assert_eq(state.snapshot().selection.focus.offset, 3)
}

///|
test "quoted fragments get fresh paths and preserve surrounding quote identity" {
  let initial : Document = {
    blocks: [Quote("destination", [Block::paragraph("a", "AB")])],
  }
  let fragment = clip([
    Quote("destination", [
      Text("a", Paragraph, [{ text: "quote", marks: [Bold], }]),
    ]),
  ])
  let state = State::new(initial)
    .unwrap()
    .apply(Select(1, 1))
    .apply(PasteFragment(fragment))
  let doc = state.snapshot().document
  assert_eq(doc.plain_text(), "A\nquote\nB")
  let paths = doc.quote_paths()
  assert_eq(paths[doc.leaves()[0].id], ["destination"])
  assert_eq(paths[doc.leaves()[2].id], ["destination"])
  assert_eq(paths[doc.leaves()[1].id].length(), 2)
  assert_true(paths[doc.leaves()[1].id][1] != "destination")
  assert_eq(doc.validate(), None)
}

///|
test "fragment import rejects invalid versions links separators and readonly composition edits" {
  let initial = State::new(Document::empty()).unwrap()
  for
    bad in [
      { ..clip([Block::paragraph("a", "x")]), version: 2, },
      clip([Text("a", Paragraph, [{ text: "bad\ntext", marks: [], }])]),
      clip([
        Text("a", Paragraph, [
          { text: "bad", marks: [Link("javascript:alert(1)")], },
        ]),
      ]),
      clip([]),
    ] {
    assert_eq(initial.apply(PasteFragment(bad)).snapshot(), initial.snapshot())
  }
  let good = clip([Block::paragraph("a", "x")])
  assert_eq(
    initial.apply(SetReadOnly(true)).apply(PasteFragment(good)).snapshot(),
    initial.snapshot(),
  )
  assert_eq(
    initial.apply(BeginComposition).apply(PasteFragment(good)).snapshot(),
    initial.snapshot(),
  )
  let typed = initial.apply(Insert("-"))
  assert_eq(typed.apply(PasteText(" ")).snapshot().document.plain_text(), "- ")
  assert_eq(
    typed.apply(PasteText(" ")).snapshot().document.leaves()[0].kind,
    Paragraph,
  )
}

///|
test "clipboard serializers emit semantic nested lists escaped marks and readable text" {
  let fragment = clip([
    Text("a", NumberedList, [
      {
        text: "A < B & C",
        marks: [Bold, Link("https://example.org/?a=1&b=2")],
      },
    ]),
    Text("b", NestedList(false, 1), [
      { text: "child\u2028next", marks: [Code], },
    ]),
    Text("c", NumberedList, []),
    Quote("q", [Text("d", Heading(2), [{ text: "Quote", marks: [Italic], }])]),
  ])
  let html = fragment.html()
  assert_true(html.contains("<ol type=\"1\"><li>"))
  assert_true(html.contains("<ul><li><code>child<br>next</code></li></ul>"))
  assert_true(html.contains("A &lt; B &amp; C"))
  assert_true(html.contains("?a=1&amp;b=2"))
  assert_true(html.contains("<blockquote><h2><em>Quote</em></h2></blockquote>"))
  assert_eq(
    fragment.plain_text(),
    "1. A < B & C\n  - child\n    next\n2. \n> Quote",
  )
  let restored : Fragment = @json.from_json(fragment.to_json())
  assert_eq(restored, fragment)
}

///|
test "clipboard HTML retains strikethrough marks" {
  let fragment = clip([
    Text("source", Paragraph, [{ text: "removed", marks: [Strikethrough], }]),
  ])
  assert_true(fragment.html().contains("<s>removed</s>"))
}

///|
test "clipboard plain text exports TeX source between math delimiters" {
  let fragment = clip(
    [
      Text("source", Paragraph, [
        { text: "before ", marks: [], },
        { text: "x", marks: [Math("alice:math:1")], },
        { text: "^2 after", marks: [], },
      ]),
    ],
    open_start=true,
    open_end=true,
  )
  assert_eq(fragment.plain_text(), "before \\(x\\)^2 after")
}

///|
test "partial quote selections open their container instead of inventing a nested quote" {
  let initial : Document = {
    blocks: [
      Quote("q", [Block::paragraph("a", "Alpha"), Block::paragraph("b", "Beta")]),
    ],
  }
  let state = State::new(initial).unwrap()
  let partial = state.apply(Select(2, 8)).snapshot().fragment().unwrap()
  assert_eq(Document::{ blocks: partial.blocks, }.quote_paths()["clip:0"], [])
  assert_eq(partial.plain_text(), "pha\nBe")
  let whole = state.apply(Select(0, 10)).snapshot().fragment().unwrap()
  assert_true(whole.blocks[0] is Quote(_, _))
  let parent_only = State::new({
      blocks: [
        Text("p", NumberedList, [{ text: "Parent", marks: [], }]),
        Text("c", NestedList(true, 1), [{ text: "Child", marks: [], }]),
      ],
    })
    .unwrap()
    .apply(Select(0, 6))
    .snapshot()
    .fragment()
    .unwrap()
  assert_eq(Document::{ blocks: parent_only.blocks, }.leaves().length(), 1)
}

///|
test "oversized clipboard selections cannot become accepted empty cut payloads" {
  let blocks = Array::makei(10001, index => Block::paragraph("b\{index}", ""))
  let state = State::new({ blocks, }).unwrap().apply(Select(0, 10000))
  assert_eq(state.snapshot().fragment(), None)
}
