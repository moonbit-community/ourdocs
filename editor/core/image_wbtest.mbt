///|
fn test_image_attrs() -> ImageAttributes {
  ImageAttributes::new("att-" + "a".repeat(32), "Diagram")
}

///|
test "images insert as atomic blocks and preserve existing prose" {
  let state = State::new({ blocks: [Block::paragraph("p", "Hello")], }).unwrap()
  let image = state.apply(InsertImage(test_image_attrs()))
  let leaves = image.snapshot().document.leaves()
  assert_eq(leaves.length(), 3)
  assert_eq(leaves[0].text, "Hello")
  assert_true(leaves[1].kind is Image(_))
  assert_eq(leaves[1].text, "\uFFFC")
  assert_true(leaves[1].runs.is_empty())
  assert_eq(leaves[2].kind, Paragraph)
  assert_eq(image.snapshot().selection.focus.block, leaves[2].id)
  assert_true(image.snapshot().document.validate() is None)
  let invalid = state.apply(
    InsertImage({ ..test_image_attrs(), attachment_id: "https://example.com", }),
  )
  assert_eq(invalid.snapshot(), state.snapshot())
}

///|
test "images support selection replacement navigation and sole-block deletion" {
  let doc : Document = {
    blocks: [Text("image", Image(test_image_attrs()), [])],
  }
  let state = State::new(doc).unwrap()
  assert_eq(state.snapshot().document.plain_text(), "\uFFFC")
  let selected = state.apply(Select(0, 1))
  let deleted = selected.apply(Backspace).snapshot().document.leaves()
  assert_eq(deleted.length(), 1)
  assert_eq(deleted[0].kind, Paragraph)
  assert_eq(deleted[0].text, "")
  let typed = selected.apply(Insert("Text")).snapshot().document.leaves()
  assert_eq(typed[0].kind, Paragraph)
  assert_eq(typed[0].text, "Text")
  let enter = selected.apply(Insert("\n")).snapshot().document.leaves()
  assert_eq(enter.length(), 2)
  assert_true(enter[0].kind is Image(_))
  assert_eq(enter[1].kind, Paragraph)
  let duplicate = selected.apply(DuplicateBlock("image")).snapshot().document.leaves()
  assert_eq(duplicate.length(), 2)
  assert_eq(duplicate[0].kind, duplicate[1].kind)
  assert_not_eq(duplicate[0].id, duplicate[1].id)
}

///|
test "image clipboard retains internal identity and exports accessible text" {
  let doc : Document = {
    blocks: [Text("image", Image(test_image_attrs()), [])],
  }
  let state = State::new(doc).unwrap().apply(Select(0, 1))
  let fragment = state.snapshot().fragment().unwrap()
  assert_true(fragment.validate())
  assert_eq(fragment.plain_text(), "Diagram")
  assert_false(fragment.html().contains("att-"))
  assert_true(fragment.html().contains("Diagram"))
  let target = State::new({ blocks: [Block::paragraph("p", "")], }).unwrap()
  let pasted = target.apply(PasteFragment(fragment)).snapshot().document
  assert_true(pasted.leaves().any(leaf => leaf.kind is Image(_)))
  assert_true(pasted.validate() is None)
}

///|
test "image alt text remains escaped in exported HTML" {
  let attrs = { ..test_image_attrs(), alt: "<tag> <img src=x> & & \" \"", }
  let fragment : Fragment = {
    version: 1,
    blocks: [Text("i", Image(attrs), [])],
    open_start: false,
    open_end: false,
  }
  let html = fragment.html()
  assert_false(html.contains("<tag>"))
  assert_false(html.contains("<img"))
  assert_true(html.contains("&lt;img"))
  assert_true(html.contains("&amp; &amp;"))
}

///|
test "Backspace after an image selects it before deleting and preserves following prose" {
  for following in ["After image", "中文😀"] {
    let doc : Document = {
      blocks: [
        Text("image", Image(test_image_attrs()), []),
        Block::paragraph("p", following),
      ],
    }
    let state = State::new(doc).unwrap().apply(Select(2, 2))
    let selected = state.apply(Backspace)
    assert_eq(selected.snapshot().document, doc)
    assert_eq(selected.snapshot().selection.anchor, {
      block: "image",
      offset: 0,
    })
    assert_eq(selected.snapshot().selection.focus, {
      block: "image",
      offset: 1,
    })
    assert_true(selected.operations.is_empty())
    assert_eq(selected.apply(Backspace).snapshot().document.blocks, [
      Block::paragraph("p", following),
    ])
  }
  let state = State::new({
    blocks: [Text("image", Image(test_image_attrs()), [])],
  }).unwrap()
  let selected = state.apply(Select(1, 1)).apply(Backspace)
  assert_eq(selected.snapshot().document, state.snapshot().document)
  assert_eq(selected.snapshot().selection.anchor.offset, 0)
  assert_eq(selected.snapshot().selection.focus.offset, 1)
  assert_eq(selected.apply(Backspace).snapshot().document.blocks, [
    Block::paragraph("image", ""),
  ])
}

///|
test "image dimension hints are optional bounded and round-trip without a schema change" {
  let legacy : ImageAttributes = @json.from_json({
    "attachment_id": "att-" + "a".repeat(32),
    "alt": "Diagram",
    "width_percent": 100,
  })
  assert_true(legacy.dimensions is None)
  assert_eq(legacy.block_alignment(), Center)
  assert_false(legacy.is_hi_dpi())
  assert_true(legacy.valid())
  let current = { ..legacy, dimensions: Some({ width: 600, height: 240, }), }
  assert_true(current.valid())
  let restored : ImageAttributes = @json.from_json(current.to_json())
  assert_eq(restored, current)
  for
    dimensions in [
      { width: 0, height: 240, },
      { width: 600, height: -1, },
      { width: 16385, height: 1, },
      { width: 8192, height: 8192, },
    ] {
    assert_false({ ..legacy, dimensions: Some(dimensions), }.valid())
  }
}
