///|
pub(all) struct ExportedDocument {
  markdown : String
  warnings : Array[Warning]
}

///|
priv struct MarkdownExport {
  warnings : Array[Warning]
  asset : (String) -> (String?, String)
}

///|
pub fn export_markdown(
  document : @core.Document,
  asset : (String) -> (String?, String),
) -> ExportedDocument {
  let exporter : MarkdownExport = { warnings: [], asset, }
  let markdown = exporter.blocks(document.blocks)
  {
    markdown: if markdown.is_empty() {
      ""
    } else {
      markdown + "\n"
    },
    warnings: exporter.warnings,
  }
}

///|
fn MarkdownExport::blocks(
  self : MarkdownExport,
  blocks : Array[@core.Block],
) -> String {
  let sections = []
  let mut list = []
  let levels = Array::make(9, 0)
  for index, block in blocks {
    if block is Text(_, kind, runs) && kind.is_list() {
      let depth = kind.list_depth().clamp(min=0, max=8)
      let prefix = if kind.is_todo() {
        if kind.todo_due() is Some(_) {
          warn(self.warnings, "formatting")
        }
        if kind.todo_checked() {
          "- [x] "
        } else {
          "- [ ] "
        }
      } else if kind.list_base() == NumberedList {
        "1. "
      } else {
        "- "
      }
      // A task marker is part of the paragraph, not list indentation.
      let indent = levels[depth]
      let continuation = indent + (if prefix.has_prefix("1.") { 3 } else { 2 })
      if depth < 8 {
        levels[depth + 1] = continuation
      }
      let text = self.runs(runs, in_table=false)
      list.push(
        " ".repeat(indent) +
        prefix +
        text.replace_all(old="\n", new="\n" + " ".repeat(continuation)),
      )
      continue
    }
    if !list.is_empty() {
      sections.push(list.join("\n"))
      list = []
    }
    let text = match block {
      Quote(_, children) =>
        self
        .blocks(children)
        .split("\n")
        .map(line => if line.is_empty() { ">" } else { "> " + line.to_owned() })
        .collect()
        .join("\n")
      Table(id, data) => self.table(id, data)
      Text(_, Divider, _) => "---"
      Text(_, Image(image), _) => self.image_markdown(image, in_table=false)
      Text(_, Attachment(file), _) =>
        self.attachment_markdown(file, in_table=false)
      Text(_, MathBlock(source), _) => "$$\n" + source + "\n$$"
      Text(_, kind, runs) if kind.is_code() => {
        if !kind.code_filename().is_empty() ||
          kind.code_height().limited ||
          kind.code_display() != @core.CodeDisplay::default() {
          warn(self.warnings, "formatting")
        }
        let code = runs.map(run => run.text).join("")
        let backticks = delimiter(code, '\u0060', 3)
        let tildes = delimiter(code, '~', 3)
        let fence = if backticks.length() <= tildes.length() {
          backticks
        } else {
          tildes
        }
        let language = kind.code_language().unwrap_or("text")
        fence +
        (if language == "text" { "" } else { language }) +
        "\n" +
        (if code.is_empty() { "" } else { code + "\n" }) +
        fence
      }
      Text(_, kind, runs) => {
        let text = self.runs(runs, in_table=false)
        match kind {
          Heading(level) =>
            "#".repeat(level) + (if text.is_empty() { "" } else { " " + text })
          _ => text
        }
      }
    }
    if !text.is_empty() {
      sections.push(text)
    } else if index + 1 < blocks.length() {
      warn(self.warnings, "empty_paragraphs")
    }
  }
  if !list.is_empty() {
    sections.push(list.join("\n"))
  }
  sections.join("\n\n")
}

///|
fn MarkdownExport::image_markdown(
  self : MarkdownExport,
  image : @core.ImageAttributes,
  in_table~ : Bool,
) -> String {
  let (path, filename) = (self.asset)(image.attachment_id)
  match path {
    Some(path) => "![" + escape_text(image.alt, in_table) + "](" + path + ")"
    None => {
      warn(self.warnings, "missing_image", detail=filename)
      escape_text(image_label(image.alt, filename), in_table)
    }
  }
}

///|
fn MarkdownExport::attachment_markdown(
  self : MarkdownExport,
  file : @core.AttachmentAttributes,
  in_table~ : Bool,
) -> String {
  let name = escape_text(file.filename, in_table)
  match (self.asset)(file.attachment_id).0 {
    Some(path) => "[" + name + "](" + path + ")"
    None => {
      warn(self.warnings, "missing_attachment", detail=file.filename)
      name
    }
  }
}

///|
fn MarkdownExport::table(
  self : MarkdownExport,
  id : String,
  table : @core.TableData,
) -> String {
  if !table.merges.is_empty() || !table.header_row || table.header_column {
    warn(self.warnings, "table_structure")
  }
  let columns = table.columns.map(column => {
    let horizontal = table.cell_alignment(id, table.rows[0], column.id)
    if table.rows.any(row => {
        table.cell_alignment(id, row, column.id) != horizontal ||
        table.cell_style(id, row, column.id).vertical != Top
      }) {
      warn(self.warnings, "table_structure")
    }
    match horizontal {
      Left => "---"
      Center => ":---:"
      Right => "---:"
    }
  })
  let data = table.rows.map(row => {
    table.columns.map(column => {
      if table.cell_visible(row, column.id) {
        self.cell(table.cell(id, row, column.id))
      } else {
        ""
      }
    })
  })
  let header = if table.header_row {
    data[0]
  } else {
    table.columns.map(_ => "")
  }
  let lines = [table_row(header), table_row(columns)]
  for index in (if table.header_row { 1 } else { 0 })..<data.length() {
    lines.push(table_row(data[index]))
  }
  lines.join("\n")
}

///|
fn table_row(fields : Array[String]) -> String {
  "| " + fields.join(" | ") + " |"
}

///|
fn MarkdownExport::cell(
  self : MarkdownExport,
  children : Array[@core.Block],
) -> String {
  if children.length() > 1 {
    warn(self.warnings, "table_structure")
  }
  children
  .map(block => {
    match block {
      Text(_, Image(image), _) => self.image_markdown(image, in_table=true)
      Text(_, Attachment(file), _) =>
        self.attachment_markdown(file, in_table=true)
      Text(_, kind, runs) => {
        if kind != Paragraph {
          warn(self.warnings, "table_structure")
        }
        if kind is MathBlock(_) {
          warn(self.warnings, "table_structure")
        }
        if kind.is_todo() {
          (if kind.todo_checked() { "☑ " } else { "☐ " }) +
          self.runs(runs, in_table=true)
        } else if kind == Divider {
          "—"
        } else {
          self.runs(runs, in_table=true)
        }
      }
      Quote(_, children) => {
        warn(self.warnings, "table_structure")
        self.cell(children)
      }
      Table(id, table) => {
        warn(self.warnings, "table_structure")
        table.rows
        .map(row => {
          table.columns
          .filter_map(column => {
            if table.cell_visible(row, column.id) {
              Some(self.cell(table.cell(id, row, column.id)))
            } else {
              None
            }
          })
          .join(" / ")
        })
        .join(" / ")
      }
    }
  })
  .filter(text => !text.is_empty())
  .join(" / ")
}

///|
priv struct ExportRun {
  text : String
  marks : Array[@core.Mark]
}

///|
fn MarkdownExport::runs(
  self : MarkdownExport,
  runs : Array[@core.Run],
  in_table~ : Bool,
) -> String {
  let parts : Array[ExportRun] = []
  for run in runs {
    let marks = []
    let mut text = run.text
    for mark in run.marks {
      match mark {
        Link(url) if @core.safe_link(url) => marks.push(mark)
        Mention(mention) => {
          warn(self.warnings, "mention")
          text = "@" + mention.name
        }
        Foreground(_) | Background(_) | Underline =>
          warn(self.warnings, "formatting")
        _ => ()
      }
    }
    for mark in [@core.Bold, @core.Italic, @core.Strikethrough, @core.Code] {
      if run.marks.contains(mark) {
        marks.push(mark)
      }
    }
    if !run.marks.contains(@core.Code) &&
      run.marks.iter().find_first(mark => mark is Math(_)) is Some(math) {
      marks.push(math)
    }
    if in_table && (text.contains("\n") || text.contains("\u2028")) {
      warn(self.warnings, "table_structure")
    }
    parts.push({ text, marks, })
  }
  let output = StringBuilder()
  write_runs(output, parts, 0, parts.length(), 0, in_table)
  output.to_string()
}

///|
fn write_runs(
  out : StringBuilder,
  parts : Array[ExportRun],
  start : Int32,
  end : Int32,
  depth : Int32,
  in_table : Bool,
) -> Unit {
  let mut index = start
  while index < end {
    let run = parts[index]
    let mark = run.marks.get(depth)
    guard mark is Some(mark) else {
      out.write_string(escape_text(run.text, in_table))
      index += 1
      continue
    }
    let mut next = index + 1
    while next < end && parts[next].marks.get(depth) == Some(mark) {
      next += 1
    }
    let inner = StringBuilder()
    if mark is (Code | Math(_)) {
      for part in parts[index:next] {
        inner.write_string(part.text)
      }
    } else {
      write_runs(inner, parts, index, next, depth + 1, in_table)
    }
    let text = inner.to_string()
    match mark {
      Bold | Italic | Strikethrough => {
        let inner = text.trim(chars=" \t")
        let left = text.length() - text.trim_start(chars=" \t").length()
        if inner.is_empty() {
          out.write_string(text)
        } else {
          let mark = match mark {
            Bold => "**"
            Italic => "*"
            Strikethrough => "~~"
            _ => ""
          }
          out.write_view(text[:left])
          out.write_string(mark)
          out.write_view(inner)
          out.write_string(mark)
          out.write_view(text[left + inner.length():])
        }
      }
      Link(url) => {
        let url = url
          .replace_all(old="&", new="&amp;")
          .replace_all(old=" ", new="%20")
          .replace_all(old="<", new="%3C")
          .replace_all(old=">", new="%3E")
          .replace_all(old="\\", new="%5C")
        let url = if in_table {
          url.replace_all(old="|", new="%7C")
        } else {
          url
        }
        out.write_string("[" + text + "](<" + url + ">)")
      }
      Code => {
        let text = text
          .replace_all(old="\n", new=" ")
          .replace_all(old="\u2028", new=" ")
        let text = if in_table {
          text.replace_all(old="|", new="\\|")
        } else {
          text
        }
        let backtick = '\u0060'
        let fence = delimiter(text, backtick, 1)
        let pad = text.has_prefix(backtick.to_string()) ||
          text.has_suffix(backtick.to_string()) ||
          (
            text.has_prefix(" ") &&
            text.has_suffix(" ") &&
            !text.trim().is_empty()
          )
        let gap = if pad { " " } else { "" }
        if !text.is_empty() {
          out.write_string(fence + gap + text + gap + fence)
        }
      }
      Math(_) => {
        let tex = text.replace_all(old="\u2028", new=" ")
        let tex = if in_table {
          tex.replace_all(old="|", new="\\|")
        } else {
          tex
        }
        let adjacent = (
            index > start && parts[index - 1].marks.get(depth) is Some(Math(_))
          ) ||
          (next < end && parts[next].marks.get(depth) is Some(Math(_)))
        let latex = adjacent ||
          tex.contains("$") ||
          tex.trim().length() != tex.length()
        out.write_string(
          if latex {
            "\\(" + tex + "\\)"
          } else {
            "$" + tex + "$"
          },
        )
      }
      _ => out.write_string(text)
    }
    index = next
  }
}

///|
fn delimiter(text : String, character : Char, minimum : Int32) -> String {
  let mut longest = 0
  let mut current = 0
  for ch in text {
    current = if ch == character { current + 1 } else { 0 }
    longest = longest.max(current)
  }
  character.to_string().repeat(minimum.max(longest + 1))
}

///|
fn escape_text(text : String, in_table : Bool) -> String {
  let output = StringBuilder()
  let mut at_start = true
  for character in text {
    if character == '\n' || character == '\u2028' {
      output.write_string(if in_table { " " } else { "\\\n" })
      at_start = true
      continue
    }
    if character == ' ' && at_start {
      output.write_string("&#32;")
      continue
    }
    if "\\*_[]<>&~$\u0060".contains(character.to_string()) ||
      (character == '|' && in_table) ||
      (at_start && "#-=+.)!".contains(character.to_string())) {
      output.write_char('\\')
    }
    output.write_char(character)
    if !character.is_ascii_digit() {
      at_start = false
    }
  }
  output.to_string()
}
