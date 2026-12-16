///|
/// Only explicit Markdown structure is evidence of intent. Paragraph wrapping,
/// entities, raw HTML, and indentation alone are common in ordinary text.
fn markdown_clipboard_fragment(text : String) -> @core.Fragment? {
  guard !text.is_empty() &&
    text.length() <= @core.clipboard_limit &&
    text.contains_any(chars="#<>*_+-.~`[]|=)") else {
    return None
  }
  let doc = @cmark.Doc::from_string(
    text,
    strict=false,
    layout=false,
    locs=false,
  )
  fn inline_signal(inline : @cmark.Inline) -> Bool {
    match inline {
      Inlines(items) => items.v.iter().any(inline_signal)
      Emphasis(_)
      | StrongEmphasis(_)
      | CodeSpan(_)
      | Link(_)
      | Autolink(_)
      | ExtStrikethrough(_) => true
      _ => false
    }
  }
  fn block_signal(block : @cmark.Block) -> Bool {
    match block {
      Blocks(items) => items.v.iter().any(block_signal)
      Paragraph(item) => inline_signal(item.v.inline)
      CodeBlock(item) => item.v.layout is Fenced(_)
      Heading(_) | List(_) | BlockQuote(_) | ThematicBreak(_) | ExtTable(_) =>
        true
      _ => false
    }
  }
  guard block_signal(doc.block) else { return None }
  fn has_raw_html_inline(inline : @cmark.Inline) -> Bool {
    match inline {
      RawHtml(_) => true
      Inlines(items) => items.v.iter().any(has_raw_html_inline)
      Emphasis(item) | StrongEmphasis(item) =>
        has_raw_html_inline(item.v.inline)
      Link(item) | Image(item) => has_raw_html_inline(item.v.text)
      Autolink(_) | CodeSpan(_) | ExtMathSpan(_) | Text(_) | Break(_) => false
      ExtStrikethrough(item) => has_raw_html_inline(item.v.0)
    }
  }
  fn has_raw_html(block : @cmark.Block) -> Bool {
    match block {
      HtmlBlock(_) => true
      Blocks(items) => items.v.iter().any(has_raw_html)
      Paragraph(item) => has_raw_html_inline(item.v.inline)
      Heading(item) => has_raw_html_inline(item.v.inline)
      BlockQuote(item) => has_raw_html(item.v.block)
      List(item) =>
        item.v.items.iter().any(list_item => has_raw_html(list_item.v.block))
      ExtFootnoteDefinition(item) => has_raw_html(item.v.block)
      ExtTable(item) =>
        item.v.rows
        .iter()
        .any(row => {
          match row.0.v {
            Header(cells) | Data(cells) =>
              cells.iter().any(cell => has_raw_html_inline(cell.0))
            Sep(_) => false
          }
        })
      _ => false
    }
  }
  guard !has_raw_html(doc.block) else { return None }
  let html = @cmark_html.from_doc(doc, safe=true) catch { _ => return None }
  // Keep inline-only Markdown inline when pasting in the middle of prose.
  html_fragment(html).bind(fragment => {
    guard clipboard_has_rich_interpretation(fragment) else { return None }
    match fragment.blocks {
      [Text(_, Paragraph, _)] =>
        Some({ ..fragment, open_start: true, open_end: true, })
      _ => Some(fragment)
    }
  })
}
