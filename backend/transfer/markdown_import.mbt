///|
pub(all) suberror TransferError {
  InvalidFile
  InvalidArchive
  TooLarge
}

///|
#derive(ToJson, Eq)
pub(all) struct Warning {
  code : String
  detail : String
}

///|
fn warn(
  warnings : Array[Warning],
  code : String,
  detail~ : String = "",
) -> Unit {
  let warning = { code, detail, }
  // Keep previews bounded even when every link or image needs conversion.
  if warnings.length() < 64 && !warnings.contains(warning) {
    warnings.push(warning)
  }
}

///|
pub(all) struct ImportedDocument {
  document : @core.Document
  warnings : Array[Warning]
}

///|
priv struct MarkdownImport {
  definitions : Map[String, @cmark.LabelDef]
  warnings : Array[Warning]
  image : (String) -> @core.ImageAttributes?
  mut next_id : Int32
}

///|
fn MarkdownImport::id(self : MarkdownImport) -> String raise TransferError {
  guard self.next_id < 10000 else { raise TooLarge }
  self.next_id += 1
  "import-\{self.next_id}"
}

///|
pub fn import_markdown(
  bytes : BytesView,
  image : (String) -> @core.ImageAttributes?,
) -> ImportedDocument raise TransferError {
  guard bytes.length() <= markdown_limit else { raise TooLarge }
  let text = @utf8.decode(bytes) catch { _ => raise InvalidFile }
  guard !text.contains("\u0000") else { raise InvalidFile }
  let text = text
    .replace_all(old="\r\n", new="\n")
    .replace_all(old="\r", new="\n")
  check_container_prefixes(text)
  let parsed = @cmark.Doc::from_string(
    text,
    strict=false,
    math_delimiters=Both,
    layout=false,
    locs=false,
  )
  let importer = { definitions: parsed.defs, warnings: [], image, next_id: 0, }
  let blocks = importer.blocks(parsed.block, 0)
  let document : @core.Document = if blocks.is_empty() {
    @core.Document::empty()
  } else {
    { blocks, }
  }
  let document = document.normalize_lists()
  guard document.validate() is None else { raise InvalidFile }
  { document, warnings: importer.warnings, }
}

///|
/// Bound nested container markers before the Markdown parser builds its AST.
fn check_container_prefixes(text : String) -> Unit raise TransferError {
  for line in text.split("\n") {
    let line = line.to_owned()
    let mut offset = 0
    let mut markers = 0
    let space = " "[0]
    let tab = "\t"[0]
    while offset < line.length() {
      let character = line[offset]
      if character == space || character == tab {
        offset += 1
        continue
      }
      if character == ">"[0] {
        offset += 1
      } else {
        guard @cmark_base.LineType::list_marker(
            line,
            start=offset,
            last=line.length() - 1,
          )
          is ListMarkerLine(_, ending) else {
          break
        }
        offset = ending + 1
      }
      markers += 1
      guard markers <= 64 else { raise TooLarge }
    }
  }
}

///|
fn MarkdownImport::blocks(
  self : MarkdownImport,
  block : @cmark.Block,
  depth : Int32,
) -> Array[@core.Block] raise TransferError {
  guard depth <= 32 else { raise TooLarge }
  match block {
    BlankLine(_) | LinkRefDefinition(_) => []
    Blocks(node) => {
      let blocks = []
      for child in node.v.iter() {
        blocks.append(self.blocks(child, depth))
      }
      blocks
    }
    Paragraph(node) =>
      match node.v.inline {
        ExtMathSpan(math) if math.v.display => {
          let lines = math.v.tex_layout.iter().map(line => line.node.v)
          let mut source = lines.join("\n")
          if source.has_prefix("\n") {
            source = source[1:].to_owned()
          }
          if source.has_suffix("\n") {
            source = source[:source.length() - 1].to_owned()
          }
          [Text(self.id(), @core.MathBlock(source), [])]
        }
        inline => self.text_blocks(inline, Paragraph)
      }
    Heading(node) => {
      if node.v.level > 4 {
        warn(self.warnings, "heading_level")
      }
      self.text_blocks(node.v.inline, Heading(node.v.level.min(4)))
    }
    BlockQuote(node) => {
      let children = self.blocks(node.v.block, depth + 1)
      if children.is_empty() {
        children.push(@core.Block::paragraph(self.id(), ""))
      }
      [Quote(self.id(), children)]
    }
    List(node) => self.list(node.v, 0, depth)
    CodeBlock(node) => {
      let (language, _) = node.v.info_string
        .bind(info => @cmark.CodeBlock::language_of_info_string(info.v))
        .unwrap_or(("text", ""))
      let code = node.v.code.iter().map(line => line.v).collect().join("\n")
      if language.to_lower() == "math" || language.to_lower() == "latex" {
        [Text(self.id(), @core.MathBlock(code), [])]
      } else {
        let language = match @core.normalize_code_language(language) {
          Some(language) => language
          None => {
            warn(self.warnings, "code_language")
            "text"
          }
        }
        [Text(self.id(), CodeBlock(language), [{ text: code, marks: [], }])]
      }
    }
    ExtMathBlock(node) => {
      let source = node.v.code.iter().map(line => line.v).collect().join("\n")
      [Text(self.id(), @core.MathBlock(source), [])]
    }
    ThematicBreak(_) => [Text(self.id(), Divider, [])]
    ExtTable(node) => [self.table(node.v)]
    HtmlBlock(node) => {
      warn(self.warnings, "html")
      let @cmark.HtmlBlock(lines) = node.v
      [
        @core.Block::paragraph(
          self.id(),
          lines.iter().map(line => line.v).collect().join("\u2028"),
        ),
      ]
    }
    ExtFootnoteDefinition(node) => {
      warn(self.warnings, "formatting")
      self.blocks(node.v.block, depth + 1)
    }
  }
}

///|
fn list_children(block : @cmark.Block) -> Array[@cmark.Block] {
  match block {
    Blocks(node) => node.v.to_array().filter(child => !(child is BlankLine(_)))
    BlankLine(_) => []
    _ => [block]
  }
}

///|
fn MarkdownImport::list(
  self : MarkdownImport,
  list : @cmark.BlockList,
  level : Int32,
  depth : Int32,
) -> Array[@core.Block] raise TransferError {
  guard depth <= 32 else { raise TooLarge }
  if level > 8 {
    warn(self.warnings, "list_structure")
  }
  let level = level.min(8)
  let numbered = list.ty is @cmark_base.Ordered(_, _)
  if list.ty is @cmark_base.Ordered(start, _) && start != 1 {
    warn(self.warnings, "list_structure")
  }
  let output = []
  for item in list.items.iter() {
    let kind = match item.v.ext_task_marker {
      Some(marker) if marker.v == 'x' || marker.v == 'X' || marker.v == ' ' =>
        @core.Todo(marker.v != ' ', level)
      Some(_) => {
        warn(self.warnings, "list_structure")
        @core.Todo(false, level)
      }
      None =>
        (if numbered { @core.NumberedList } else { @core.BulletedList }).with_list_depth(
          level,
        )
    }
    let children = list_children(item.v.block)
    let start = if children.get(0) is Some(Paragraph(node)) {
      output.append(self.text_blocks(node.v.inline, kind))
      1
    } else {
      output.push(Text(self.id(), kind, []))
      0
    }
    for index in start..<children.length() {
      match children[index] {
        List(node) => output.append(self.list(node.v, level + 1, depth + 1))
        child => {
          warn(self.warnings, "list_structure")
          output.append(self.blocks(child, depth + 1))
        }
      }
    }
  }
  output
}

///|
fn MarkdownImport::table(
  self : MarkdownImport,
  table : @cmark.Table,
) -> @core.Block raise TransferError {
  let rows : Array[@cmark.Seq[(@cmark.Inline, @cmark.TableCellLayout)]] = []
  let mut alignment : @cmark.Seq[@cmark.Node[@cmark.TableSep]] = @cmark.Seq::empty()
  for entry in table.rows.iter() {
    match entry.0.v {
      Header(cells) | Data(cells) => rows.push(cells)
      Sep(cells) => alignment = cells
    }
  }
  guard table.col_count > 0 &&
    table.col_count <= 32 &&
    rows.length() <= 200 &&
    rows.length() * table.col_count <= 4000 else {
    raise TooLarge
  }
  let table_id = self.id()
  let row_ids = Array::makei(rows.length(), index => "row-\{index}")
  let columns : Array[@core.TableColumn] = Array::makei(table.col_count, index => {
    id: "column-\{index}",
    width: @core.default_table_column_width,
  })
  let cells = Map([])
  let styles : Map[String, @core.CellStyle] = Map([])
  for row, entries in rows {
    for column, axis in columns {
      let key = @core.table_cell_id(table_id, row_ids[row], axis.id)
      let inline = entries
        .get(column)
        .map(entry => entry.0)
        .unwrap_or(@cmark.Inline::empty())
      cells[key] = self.text_blocks(inline, Paragraph)
      if alignment.get(column)
        is Some({ v: @cmark.TableSep((Some(align), _)), .. }) {
        let horizontal : @core.CellAlignment = match align {
          Left => Left
          Center => Center
          Right => Right
        }
        if horizontal != Left {
          styles[key] = { horizontal, vertical: Top, }
        }
      }
    }
  }
  Table(table_id, {
    rows: row_ids,
    columns,
    cells,
    header_row: true,
    header_column: false,
    fill_column: None,
    alignment: Center,
    cell_styles: styles,
    row_heights: Map([]),
    merges: [],
  })
}

///|
priv enum InlinePart {
  TextRun(@core.Run)
  ImageRun(@core.ImageAttributes)
}

///|
fn MarkdownImport::text_blocks(
  self : MarkdownImport,
  inline : @cmark.Inline,
  kind : @core.TextKind,
) -> Array[@core.Block] raise TransferError {
  let parts = []
  self.inline(inline, [], parts, 0)
  let blocks : Array[@core.Block] = []
  let mut runs : Array[@core.Run] = []
  for part in parts {
    match part {
      TextRun(run) => runs.push(run)
      ImageRun(image) => {
        if !runs.is_empty() || (kind.is_list() && blocks.is_empty()) {
          blocks.push(
            Text(
              self.id(),
              if blocks.is_empty() {
                kind
              } else {
                Paragraph
              },
              runs,
            ),
          )
          runs = []
        }
        blocks.push(Text(self.id(), Image(image), []))
      }
    }
  }
  if !runs.is_empty() || blocks.is_empty() {
    blocks.push(
      Text(self.id(), if blocks.is_empty() { kind } else { Paragraph }, runs),
    )
  }
  blocks
}

///|
fn push_run(
  parts : Array[InlinePart],
  text : String,
  marks : Array[@core.Mark],
) -> Unit {
  if !text.is_empty() {
    parts.push(TextRun({ text, marks, }))
  }
}

///|
fn MarkdownImport::inline(
  self : MarkdownImport,
  inline : @cmark.Inline,
  marks : Array[@core.Mark],
  parts : Array[InlinePart],
  depth : Int32,
) -> Unit raise TransferError {
  guard depth <= 64 else { raise TooLarge }
  match inline {
    Text(node) => push_run(parts, node.v, marks)
    Break(_) => push_run(parts, "\u2028", marks)
    Inlines(node) =>
      for child in node.v.iter() {
        self.inline(child, marks, parts, depth + 1)
      }
    StrongEmphasis(node) =>
      self.inline(node.v.inline, with_mark(marks, Bold), parts, depth + 1)
    Emphasis(node) =>
      self.inline(node.v.inline, with_mark(marks, Italic), parts, depth + 1)
    CodeSpan(node) => push_run(parts, node.v.code(), with_mark(marks, Code))
    Link(node) => {
      let url = self.destination(node.v)
      let marks = self.link_marks(url, marks)
      self.inline(node.v.text, marks, parts, depth + 1)
    }
    Autolink(node) => {
      let text = node.v.link.v
      let url = if node.v.is_email { "mailto:" + text } else { text }
      push_run(parts, text, self.link_marks(url, marks))
    }
    Image(node) => {
      let url = self.destination(node.v)
      let alt = node.v.text
        .to_plain_text(break_on_soft=false)
        .iter()
        .map(line => line.iter().collect().join(""))
        .collect()
        .join(" ")
      let filename = link_filename(url)
      if (
          url.to_lower().has_prefix("https://") ||
          url.to_lower().has_prefix("http://")
        ) &&
        @core.safe_link(url) {
        warn(self.warnings, "external_image")
        push_run(
          parts,
          if alt.is_empty() {
            url
          } else {
            alt
          },
          with_mark(marks, Link(url)),
        )
      } else if (self.image)(url) is Some(image) {
        parts.push(ImageRun({ ..image, alt: clean_alt(alt), }))
      } else {
        warn(self.warnings, "missing_image", detail=filename)
        push_run(parts, image_label(alt, filename), marks)
      }
    }
    RawHtml(node) => {
      let @cmark.InlineRawHtml(lines) = node.v
      warn(self.warnings, "html")
      push_run(
        parts,
        lines.iter().map(line => line.to_string()).collect().join("\u2028"),
        marks,
      )
    }
    ExtStrikethrough(node) => {
      let @cmark.InlineStrikethrough(child) = node.v
      self.inline(child, with_mark(marks, Strikethrough), parts, depth + 1)
    }
    ExtMathSpan(node) =>
      if node.v.display {
        warn(self.warnings, "formatting")
        push_run(parts, node.v.tex(), marks)
      } else {
        push_run(parts, node.v.tex(), with_mark(marks, @core.Math(self.id())))
      }
  }
}

///|
fn MarkdownImport::destination(
  self : MarkdownImport,
  link : @cmark.InlineLink,
) -> String {
  match link.reference_definition(self.definitions) {
    Some(LinkDef(node)) => node.v.dest.map(dest => dest.v).unwrap_or("")
    _ => ""
  }
}

///|
fn MarkdownImport::link_marks(
  self : MarkdownImport,
  url : String,
  marks : Array[@core.Mark],
) -> Array[@core.Mark] {
  if @core.safe_link(url) && url.length() <= 2048 {
    with_mark(marks, Link(url))
  } else {
    warn(self.warnings, "link")
    marks
  }
}

///|
fn with_mark(marks : Array[@core.Mark], mark : @core.Mark) -> Array[@core.Mark] {
  if marks.contains(mark) {
    marks
  } else {
    [..marks, mark]
  }
}

///|
fn clean_alt(alt : String) -> String {
  let output = StringBuilder()
  let mut length = 0
  for character in alt {
    length += if character.to_int() > 0xffff { 2 } else { 1 }
    if length > 1024 {
      break
    }
    if character >= ' ' && character != '\u007f' {
      output.write_char(character)
    }
  }
  output.to_string()
}

///|
fn image_label(alt : String, filename : String) -> String {
  if alt.is_empty() && filename.is_empty() {
    "[Image unavailable]"
  } else if filename.is_empty() {
    alt
  } else if alt.is_empty() || alt == filename {
    filename
  } else {
    "\{alt} [\{filename}]"
  }
}
