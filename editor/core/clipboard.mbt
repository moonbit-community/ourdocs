///|
pub let clipboard_limit : Int32 = 1048576

///|
pub fn Fragment::validate(self : Fragment) -> Bool {
  self.valid_fragment(allow_mentions=false)
}

///|
fn Fragment::valid_fragment(self : Fragment, allow_mentions~ : Bool) -> Bool {
  if self.version != 1 || self.blocks.is_empty() {
    return false
  }
  let doc : Document = { blocks: self.blocks, }
  doc.validate() is None &&
  (
    allow_mentions ||
    !doc
    .leaves()
    .any(leaf => leaf.runs.any(run => run.marks.any(mark => mark is Mention(_))))
  ) &&
  doc.leaves().length() <= 10000 &&
  doc.plain_text().length() <= clipboard_limit
}

///|
pub fn Snapshot::fragment(self : Snapshot) -> Fragment? {
  let (start, end) = selected_bounds(self)
  if start == end || end - start > clipboard_limit {
    return None
  }
  let left = self.document.point_at(start)
  let right = self.document.point_at(end)
  let leaves = self.document.leaves()
  let last = leaves.iter().find_first(leaf => leaf.id == right.block).unwrap()
  let mut active = false
  let selected : Set[String] = Set([])
  for leaf in leaves {
    if leaf.id == left.block {
      active = true
    }
    if active &&
      (!leaf.kind.is_atomic() || (leaf.start < end && leaf.start + 1 > start)) {
      selected.insert(leaf.id)
    }
    if leaf.id == right.block {
      break
    }
  }
  fn slice(blocks : Array[Block]) -> Array[Block] {
    let result = []
    for block in blocks {
      match block {
        Text(id, kind, runs) if selected.contains(id) => {
          let length = runs.map(run => run.text).join("").length()
          result.push(
            Text(
              id,
              kind,
              slice_runs(
                runs,
                if id == left.block {
                  left.offset
                } else {
                  0
                },
                if id == right.block {
                  right.offset
                } else {
                  length
                },
              ),
            ),
          )
        }
        Quote(id, children) => {
          let children = slice(children)
          if !children.is_empty() {
            let original = Document::{ blocks: [block], }.leaves()
            let whole = start <=
              self.document.offset_of({ block: original[0].id, offset: 0, }) &&
              end >=
              self.document.offset_of({
                block: original.last().unwrap().id,
                offset: original.last().unwrap().text.length(),
              })
            if whole ||
              list_content_owner(id)
              .map(owner => selected.contains(owner))
              .unwrap_or(false) {
              result.push(Quote(id, children))
            } else {
              result.append(children)
            }
          }
        }
        Table(id, data) => {
          let children = Document::{ blocks: data.children(id), }.leaves()
          if children.all(leaf => selected.contains(leaf.id)) {
            result.push(block)
          } else {
            result.append(slice(data.children(id)))
          }
        }
        _ => ()
      }
    }
    result
  }
  let doc = Document::{ blocks: slice(self.document.blocks), }.normalize_lists()
  // Clipboard IDs only describe this fragment's local quote topology.
  let mut counter = 0
  let owners : Map[String, String] = Map([])
  fn rekey(blocks : Array[Block]) -> Array[Block] {
    blocks.map(block => {
      let id = "clip:\{counter}"
      counter += 1
      match block {
        Text(old, kind, runs) => {
          if kind.is_list() {
            owners[old] = id
          }
          Text(id, kind, normalize_runs(runs.map(run => run.without_mention())))
        }
        Quote(old, children) =>
          Quote(
            list_content_owner(old)
            .bind(owner => owners.get(owner))
            .map(list_content_id)
            .unwrap_or(id),
            rekey(children),
          )
        Table(old, data) => {
          let cells = Map([])
          for row in data.rows {
            for column in data.columns {
              cells[table_cell_id(id, row, column.id)] = rekey(
                data.cell(old, row, column.id),
              )
            }
          }
          Table(id, {
            ..data,
            cells,
            cell_styles: data.rekey_alignments(old, id, data.rows, data.columns),
          })
        }
      }
    })
  }
  let fragment : Fragment = {
    version: 1,
    blocks: rekey(doc.blocks),
    open_start: selected.contains(left.block) && left.offset > 0,
    open_end: selected.contains(right.block) &&
    right.offset < last.text.length(),
  }
  if fragment.validate() {
    Some(fragment)
  } else {
    None
  }
}

///|
/// Rebuild containers from leaf paths using the same stable split convention
/// as the shared projection. Unaffected leaf identities and runs are retained.
fn clipboard_document(
  leaves : Array[Leaf],
  paths : Map[String, Array[String]],
) -> Document {
  let used : Set[String] = Set::from_array(leaves.map(leaf => leaf.id))
  fn build(start : Int32, end : Int32, depth : Int32) -> Array[Block] {
    let out = []
    let mut cursor = start
    while cursor < end {
      let leaf = leaves[cursor]
      let path = paths[leaf.id]
      if path.length() <= depth || depth >= 32 {
        out.push(Text(leaf.id, leaf.kind, normalize_runs(leaf.runs)))
        cursor += 1
      } else {
        let original = path[depth]
        let mut next = cursor + 1
        while next < end &&
              paths[leaves[next].id].length() > depth &&
              paths[leaves[next].id][depth] == original {
          next += 1
        }
        let mut id = original
        if used.contains(id) {
          id = "\{original}~\{leaf.id}~\{depth}"
        }
        while used.contains(id) {
          id += "~"
        }
        used.insert(id)
        out.push(Quote(id, build(cursor, next, depth + 1)))
        cursor = next
      }
    }
    out
  }
  { blocks: build(0, leaves.length(), 0), }
}

///|
/// Plan one replacement followed by scoped metadata/format operations. Only
/// selected text is deleted; prefix and suffix shared characters survive.
fn paste_fragment(
  state : State,
  fragment : Fragment,
  allow_mentions~ : Bool = false,
) -> State {
  if !fragment.valid_fragment(allow_mentions~) {
    return state
  }
  let source = Document::{ blocks: fragment.blocks, }.copy().normalize_lists()
  let incoming = source.leaves()
  let (start, end) = selected_bounds(state.current)
  if clear_selected_document(state, start, end) is Some(cleared) {
    let next = paste_fragment(cleared, fragment, allow_mentions~)
    if next.operations.is_empty() {
      return state
    }
    return { ..next, operations: [..cleared.operations, ..next.operations], }
  }
  let doc = state.current.document
  let left = doc.point_at(start)
  let right = doc.point_at(end)
  let first = doc
    .leaves()
    .iter()
    .find_first(leaf => leaf.id == left.block)
    .unwrap()
  let last = doc
    .leaves()
    .iter()
    .find_first(leaf => leaf.id == right.block)
    .unwrap()
  if first.kind.is_atomic() && left.offset == 1 && left.block != right.block {
    let leaves = doc.leaves()
    let next = leaves[leaves.filter(leaf => leaf.start <= first.start).length()]
    return paste_fragment(
      { ..state, current: select(state.current, next.start, end), },
      fragment,
      allow_mentions~,
    )
  }
  if last.kind.is_atomic() && right.offset == 0 && left.block != right.block {
    let leaves = doc.leaves()
    let previous = leaves[leaves
      .filter(leaf => leaf.start < last.start)
      .length() -
      1]
    return paste_fragment(
      {
        ..state,
        current: select(
          state.current,
          start,
          previous.start + previous.text.length(),
        ),
      },
      fragment,
      allow_mentions~,
    )
  }
  let selected_code = first.kind.is_code() &&
    left.offset == 0 &&
    left.block != right.block
  if first.kind.is_atomic() || selected_code {
    let paragraph = if start == end {
      insert_sibling(state, first.id, Paragraph, left.offset == 1)
    } else {
      block_to_paragraph(state, first.id)
    }
    let next = paste_fragment(paragraph, fragment, allow_mentions~)
    return { ..next, operations: [..paragraph.operations, ..next.operations], }
  }
  let inline = incoming.length() == 1 &&
    !incoming[0].kind.is_atomic() &&
    (fragment.open_start || fragment.open_end)
  let destination_depth = doc.quote_paths()[first.id].length()
  if !inline &&
    source
    .quote_paths()
    .values()
    .any(path => path.length() + destination_depth > 32) {
    return state
  }
  let before = !inline && !fragment.open_start && left.offset > 0
  let after = !inline && !fragment.open_end && right.offset < last.text.length()
  let value = (if before { "\n" } else { "" }) +
    incoming
    .map(leaf => if leaf.kind.is_atomic() { "" } else { leaf.text })
    .join("\n") +
    (if after { "\n" } else { "" })
  if first.kind.is_code() {
    return replace_text(
      state,
      start,
      end,
      if incoming.any(leaf => leaf.kind.is_atomic()) {
        fragment.plain_text()
      } else {
        source.plain_text()
      },
    )
  }
  let parts = incoming.map(leaf => {
    if leaf.kind.is_atomic() {
      ""
    } else {
      leaf.text
    }
  })
  if before {
    parts.insert(0, "")
  }
  if after {
    parts.push("")
  }
  let next = replace_text(
    { ..state, current: { ..state.current, marks: [], }, },
    start,
    end,
    value,
    parts~,
  )
  if next.operations.is_empty() && incoming[0].text.is_empty() {
    // A copied empty block still carries structure.
    if inline {
      return state
    }
  }
  let paths = next.current.document.quote_paths()
  let destination_path = doc.quote_paths()[first.id]
  let source_paths = source.quote_paths()
  let original_paths = doc.quote_paths()
  // The text replacement is an intermediate projection. Restore untouched
  // kinds before assigning fragment metadata so temporary missing parents do
  // not flatten an existing descendant that the final paste reconnects.
  let originals = Map::from_array(
    doc.leaves().map(leaf => (leaf.id, leaf.kind)),
  )
  let leaves = next.current.document
    .leaves()
    .map(leaf => { ..leaf, kind: originals.get(leaf.id).unwrap_or(leaf.kind), })
  let first_index = leaves.filter(leaf => leaf.start < first.start).length()
  let offset = if before { 1 } else { 0 }
  let operations = next.operations.copy()
  let replacement = match operations {
    [
      ReplaceRange(left, right, _, _, ids)
      | ReplaceParts(left, right, _, _, ids),
    ] if !ids.is_empty() &&
      first.text.is_empty() &&
      doc.blocks is [Text(_, _, _)] => Some((left, right))
    _ => None
  }
  // An empty body has no visible prefix or suffix to reformat. Insert the
  // incoming markers and their runs together in the original replacement.
  let rich : Array[RichPart] = []
  let mut counter = next.next_id
  let math_ids : Map[String, String] = Map([])
  let mut reserved = next.current.document
  let quotes : Map[String, String] = Map([])
  let targets = Map::from_array(
    incoming.mapi((index, leaf) => {
      (leaf.id, leaves[first_index + offset + index].id)
    }),
  )
  for leaf in incoming {
    for quote in source_paths[leaf.id] {
      if list_content_owner(quote).bind(owner => targets.get(owner))
        is Some(owner) {
        quotes[quote] = list_content_id(owner)
      } else if !quotes.contains(quote) {
        let (id, n) = fresh_id(reserved, counter, state.prefix)
        counter = n
        quotes[quote] = id
        reserved = { blocks: [..reserved.blocks, Block::paragraph(id, "")], }
      }
    }
  }
  let definitions = doc.table_definitions()
  for table, data in source.table_definitions() {
    let target = quotes[table]
    definitions[target] = {
      ..data,
      cells: Map([]),
      cell_styles: data.rekey_alignments(table, target, data.rows, data.columns),
    }
    operations.append([
      EditTable(target, Create(data.rows, data.columns)),
      EditTable(target, SetHeaderRow(data.header_row)),
      EditTable(target, SetHeaderColumn(data.header_column)),
      EditTable(target, SetFillColumn(data.fill_column)),
      EditTable(target, SetAlignment(data.alignment)),
    ])
    for edit in data.property_edits(table) {
      operations.push(EditTable(target, edit))
    }
    for row in data.rows {
      for column in data.columns {
        quotes[table_cell_id(table, row, column.id)] = table_cell_id(
          target,
          row,
          column.id,
        )
      }
    }
  }
  for index, item in incoming {
    let at = first_index + offset + index
    let target = leaves[at]
    let run_start = if index == 0 && !before { left.offset } else { 0 }
    let keep_kind = inline || (index == 0 && fragment.open_start)
    let kind = if keep_kind {
      first.kind
    } else {
      item.kind.with_list_depth(
        (item.kind.list_depth() +
        (if first.kind.is_list() && item.kind.is_list() {
          first.kind.list_depth()
        } else {
          0
        })).min(max_list_depth),
      )
    }
    let path = if keep_kind {
      destination_path.copy()
    } else {
      let result = destination_path.copy()
      result.append(source_paths[item.id].map(id => quotes[id]))
      result[:result.length().min(32)].to_owned()
    }
    let inserted_runs = if kind.is_code() {
      item.runs.map(run => { text: run.text, marks: [], })
    } else {
      item.runs.map(run => {
        text: run.text.replace_all(old="\n", new="\u2028"),
        marks: run.marks.map(mark => {
          if mark is Math(id) {
            let replacement = match math_ids.get(id) {
              Some(value) => value
              None => {
                let value = "\{state.prefix}:math:\{counter}"
                counter += 1
                math_ids[id] = value
                value
              }
            }
            Math(replacement)
          } else {
            mark
          }
        }),
      })
    }
    let runs = slice_runs(target.runs, 0, run_start)
    runs.append(inserted_runs)
    runs.append(
      slice_runs(
        target.runs,
        run_start + (if item.kind.is_atomic() { 0 } else { item.text.length() }),
        target.text.length(),
      ),
    )
    leaves[at] = {
      ..target,
      kind,
      runs: if kind.is_atomic() {
        []
      } else {
        normalize_runs(runs)
      },
    }
    if replacement is Some(_) {
      rich.push({
        runs: inserted_runs,
        marker: if index == 0 {
          None
        } else {
          Some((target.id, kind, path))
        },
      })
    }
    let inserted_marker = replacement is Some(_) && index != 0
    if !inserted_marker && target.kind.list_base() != kind.list_base() {
      operations.push(SetBlockKind(target.id, kind.list_base()))
    }
    if !inserted_marker && kind.is_list() {
      operations.push(SetListDepth(target.id, kind.list_depth()))
    }
    if !inserted_marker && paths[target.id] != path {
      operations.push(SetQuotePath(target.id, path))
    }
    paths[target.id] = path
    if replacement is Some(_) {
      continue
    }
    let mut position = run_start
    for run in item.runs {
      for mark in run.marks {
        operations.push(
          FormatRange(
            { block: target.id, offset: position, },
            { block: target.id, offset: position + run.text.length(), },
            mark,
            true,
          ),
        )
      }
      position += run.text.length()
    }
  }
  if after {
    let at = first_index + offset + incoming.length()
    let target = leaves[at]
    leaves[at] = { ..target, kind: last.kind, }
    operations.push(SetBlockKind(target.id, last.kind.list_base()))
    if last.kind.is_list() {
      operations.push(SetListDepth(target.id, last.kind.list_depth()))
    }
    paths[target.id] = original_paths[last.id]
    operations.push(SetQuotePath(target.id, paths[target.id]))
  }
  if replacement is Some((left, right)) {
    operations[0] = ReplaceRichParts(left, right, rich)
  }
  let document = clipboard_document(leaves, paths)
    .restore_tables(definitions)
    .normalize_lists()
  let caret_leaf = leaves[first_index + offset + incoming.length() - 1]
  let caret : Point = {
    block: caret_leaf.id,
    offset: (if incoming.length() == 1 && !before { left.offset } else { 0 }) +
    incoming.last().unwrap().text.length(),
  }
  record(
    next,
    {
      document,
      selection: { anchor: caret, focus: caret, },
      marks: marks_at(document, caret),
    },
    counter,
    operations,
  )
}

///|
fn clipboard_escape(value : String) -> String {
  value
  .replace_all(old="&", new="&amp;")
  .replace_all(old="<", new="&lt;")
  .replace_all(old=">", new="&gt;")
  .replace_all(old="\"", new="&quot;")
}

///|
fn clipboard_plain_inline(runs : Array[Run]) -> String {
  let output = StringBuilder()
  let mut index = 0
  while index < runs.length() {
    let run = runs[index]
    match run.marks.iter().find_first(mark => mark is Math(_)) {
      Some(Math(id)) => {
        output.write_string("\\(")
        while index < runs.length() &&
              runs[index].marks.iter().find_first(mark => mark is Math(_)) ==
              Some(Math(id)) {
          output.write_string(
            runs[index].text.replace_all(old="\u2028", new=" "),
          )
          index += 1
        }
        output.write_string("\\)")
      }
      _ => {
        output.write_string(run.text)
        index += 1
      }
    }
  }
  output.to_string()
}

///|
fn clipboard_inline(runs : Array[Run]) -> String {
  runs
  .map(run => {
    let mut html = clipboard_escape(run.text).replace(old="\u2028", new="<br>")
    for mark in normalize_marks(run.marks) {
      html = match mark {
        Bold => "<strong>\{html}</strong>"
        Italic => "<em>\{html}</em>"
        Underline => "<u>\{html}</u>"
        Strikethrough => "<s>\{html}</s>"
        Foreground(color) =>
          "<span data-ourdocs-text-color=\"\{color.key()}\" style=\"color:\{color.light_hex()}\">\{html}</span>"
        Background(color) =>
          "<span data-ourdocs-background-color=\"\{color.key()}\" style=\"background-color:\{color.clipboard_css()}\">\{html}</span>"
        Code => "<code>\{html}</code>"
        Math(id) =>
          "<span data-ourdocs-math=\"\{clipboard_escape(id)}\">\{html}</span>"
        Link(url) => "<a href=\"\{clipboard_escape(url)}\">\{html}</a>"
        Mention(_) => html
      }
    }
    html
  })
  .join("")
}

///|
fn clipboard_due_text(due : TodoDue) -> String {
  " (" +
  due.text() +
  (if due.time.is_empty() { "" } else { " " + due.zone }) +
  ")"
}

///|
pub fn Fragment::html(
  self : Fragment,
  image_slot~ : (ImageAttributes) -> Int32? = _ => None,
) -> String {
  if !self.validate() {
    return ""
  }
  fn render(blocks : Array[Block], in_cell : Bool) -> String {
    let out : Array[String] = []
    fn list(
      start : Int32,
      depth : Int32,
      family : TextKind,
    ) -> (String, Int32) {
      let ordered = family == NumberedList
      let tag = if ordered { "ol" } else { "ul" }
      let style = if ordered {
        " type=\"\{["1", "a", "i"][depth % 3]}\""
      } else {
        ""
      }
      let html = ["<\{tag}\{style}>"]
      let mut cursor = start
      while cursor < blocks.length() {
        guard blocks[cursor] is Text(owner, kind, runs) &&
          kind.is_list() &&
          kind.list_depth() == depth &&
          kind.list_family() == family else {
          break
        }
        let task = match kind {
          Todo(checked, _) | ScheduledTodo(checked, _, _) =>
            " data-ourdocs-todo=\"true\" data-checked=\"" +
            checked.to_string() +
            "\""
          _ => ""
        }
        let checkbox = match kind {
          Todo(checked, _) | ScheduledTodo(checked, _, _) =>
            "<input type=\"checkbox\" disabled" +
            (if checked { " checked" } else { "" }) +
            ">"
          _ => ""
        }
        let due = match kind.todo_due() {
          Some(due) => {
            let datetime = if due.time.is_empty() {
              due.date
            } else {
              due.date + "T" + due.time
            }
            let metadata = clipboard_escape(
              @json.ToJson::to_json(due).stringify(),
            )
            "<time datetime=\"\{datetime}\" data-ourdocs-todo-due=\"\{metadata}\">\{clipboard_escape(clipboard_due_text(due))}</time>"
          }
          None => ""
        }
        html.push("<li" + task + ">" + checkbox + clipboard_inline(runs) + due)
        cursor += 1
        if blocks.get(cursor) is Some(Quote(key, content)) &&
          list_content_owner(key) == Some(owner) {
          let mut rich_start = 0
          fn append_rich(end : Int32) {
            if rich_start < end {
              html.push(
                "<div data-ourdocs-list-content=\"true\">" +
                render(content[rich_start:end].to_owned(), in_cell) +
                "</div>",
              )
            }
          }
          for index, block in content {
            match block {
              Text(_, Paragraph, runs) => {
                append_rich(index)
                // Feishu keeps line breaks in a list item as continuation lines.
                html.push(
                  "<span data-ourdocs-list-paragraph=\"true\"><br>" +
                  clipboard_inline(runs) +
                  "</span>",
                )
                rich_start = index + 1
              }
              _ => ()
            }
          }
          append_rich(content.length())
          cursor += 1
        }
        while cursor < blocks.length() {
          guard blocks[cursor] is Text(_, child_kind, _) &&
            child_kind.is_list() &&
            child_kind.list_depth() > depth else {
            break
          }
          let (nested, next) = list(
            cursor,
            child_kind.list_depth(),
            child_kind.list_family(),
          )
          html.push(nested)
          cursor = next
        }
        html.push("</li>")
      }
      html.push("</\{tag}>")
      (html.join(""), cursor)
    }
    let mut cursor = 0
    while cursor < blocks.length() {
      match blocks[cursor] {
        Table(id, data) => {
          let rows = []
          for row in data.rows {
            let cells = []
            for column in data.columns {
              if !data.cell_visible(row, column.id) {
                continue
              }
              let (row_span, column_span) = data.cell_span(row, column.id)
              let tag = if (row == data.rows[0] && data.header_row) ||
                (
                  column.id == data.columns[0].id &&
                  data.header_column &&
                  column_span == 1
                ) {
                "th"
              } else {
                "td"
              }
              let (element, part) = if in_cell {
                ("div", " data-ourdocs-nested-part=\"\{tag}\"")
              } else {
                (tag, "")
              }
              let style = data.cell_style(id, row, column.id)
              let horizontal = style.horizontal.css_value()
              let vertical = style.vertical.css_value()
              let presentation = if in_cell {
                " style=\"text-align:\{horizontal};vertical-align:\{vertical}\""
              } else {
                let width = if column_span == 1 {
                  " width=\"\{column.width}\""
                } else {
                  ""
                }
                width +
                " style=\"border:1px solid #b6b9bf;padding:4px 8px;text-align:\{horizontal};vertical-align:\{vertical}\""
              }
              cells.push(
                "<\{element}\{part}\{presentation} rowspan=\"" +
                row_span.to_string() +
                "\" colspan=\"" +
                column_span.to_string() +
                "\">" +
                render(data.cell(id, row, column.id), true) +
                "</\{element}>",
              )
            }
            let body = cells.join("")
            rows.push(
              if in_cell {
                "<blockquote data-ourdocs-nested-part=\"tr\">\{body}</blockquote>"
              } else {
                "<tr>\{body}</tr>"
              },
            )
          }
          let columns = data.columns
            .map(column => {
              let attrs = " data-ourdocs-column-width=\"" +
                column.width.to_string() +
                "\" data-ourdocs-fill-column=\"" +
                (data.fill_column == Some(column.id)).to_string() +
                "\""
              if in_cell {
                "<span data-ourdocs-nested-part=\"col\"\{attrs}></span>"
              } else {
                "<col width=\"\{column.width}\" style=\"width:\{column.width}px\"\{attrs}>"
              }
            })
            .join("")
          let rows = rows.join("")
          if in_cell {
            // Feishu drops nested tables but can paste their rows as grouped content.
            out.push(
              "<div data-ourdocs-nested-part=\"table\">\{columns}\{rows}</div>",
            )
          } else {
            // Feishu imports this class as an editable document table.
            out.push(
              "<table class=\"ace-table\"><colgroup>\{columns}</colgroup><tbody>\{rows}</tbody></table>",
            )
          }
          cursor += 1
        }
        Quote(_, children) => {
          out.push("<blockquote>\{render(children, in_cell)}</blockquote>")
          cursor += 1
        }
        Text(_, kind, _) if kind.is_list() => {
          let (html, next) = list(cursor, kind.list_depth(), kind.list_family())
          out.push(html)
          cursor = next
        }
        Text(_, kind, runs) => {
          if kind.code_language() is Some(language) {
            let code = clipboard_escape(runs.map(run => run.text).join(""))
            out.push(
              "<pre><code class=\"language-\{clipboard_escape(language)}\">\{code}</code></pre>",
            )
            cursor += 1
            continue
          }
          if kind is Image(attrs) {
            let alt = clipboard_escape(attrs.alt)
            let slot = match image_slot(attrs) {
              Some(index) => " data-ourdocs-image-slot=\"\{index}\""
              None => ""
            }
            out.push("<p\{slot}>\{alt}</p>")
            cursor += 1
            continue
          }
          if kind is Attachment(attrs) {
            out.push("<p>" + clipboard_escape(attrs.filename) + "</p>")
            cursor += 1
            continue
          }
          if kind == Divider {
            out.push("<hr>")
            cursor += 1
            continue
          }
          if kind is MathBlock(source) {
            out.push(
              "<pre><code class=\"language-math\">" +
              clipboard_escape(source) +
              "</code></pre>",
            )
            cursor += 1
            continue
          }
          let tag = match kind {
            Heading(level) => "h\{level}"
            _ => "p"
          }
          let text = clipboard_inline(runs)
          out.push("<\{tag}>\{text}</\{tag}>")
          cursor += 1
        }
      }
    }
    out.join("")
  }
  let doc = Document::{ blocks: self.blocks, }.normalize_lists()
  "<div data-ourdocs-fragment=\"1\" data-open-start=\"\{self.open_start}\" data-open-end=\"\{self.open_end}\" style=\"white-space:pre-wrap\">\{render(doc.blocks, false)}</div>"
}

///|
pub fn Fragment::plain_text(self : Fragment) -> String {
  if !self.validate() {
    return ""
  }
  let doc = Document::{ blocks: self.blocks, }.normalize_lists()
  let inline = doc.leaves().length() == 1 && (self.open_start || self.open_end)
  let lines : Array[String] = []
  fn walk(blocks : Array[Block], quoted : Bool, indent : String) {
    let counts : Map[Int32, Int32] = Map([])
    let mut item_indent = indent
    for block in blocks {
      match block {
        Table(id, data) =>
          for row in data.rows {
            lines.push(
              indent +
              data.columns
              .map(column => {
                Document::{ blocks: data.cell(id, row, column.id), }.plain_text()
              })
              .join("\t"),
            )
          }
        Quote(key, children) if list_content_owner(key) is Some(_) =>
          walk(children, quoted, item_indent)
        Quote(_, children) => {
          counts.clear()
          walk(children, true, indent)
        }
        Text(_, kind, runs) => {
          let depth = kind.list_depth()
          if kind is Image(attrs) {
            lines.push(indent + attrs.alt)
            counts.clear()
            continue
          }
          if kind is Attachment(attrs) {
            lines.push(indent + attrs.filename)
            counts.clear()
            continue
          }
          if kind == Divider {
            lines.push(indent + (if quoted { "> ---" } else { "---" }))
            counts.clear()
            continue
          }
          if kind is MathBlock(source) {
            lines.push(indent + "$$\n" + source + "\n$$")
            counts.clear()
            continue
          }
          let prefix = if !inline && kind.is_list() {
            for key in counts.keys().to_array() {
              if key > depth {
                counts.remove(key) |> ignore
              }
            }
            let n = counts.get(depth).unwrap_or(0) + 1
            counts[depth] = if kind.list_base() == NumberedList { n } else { 0 }
            "  ".repeat(depth) +
            (match kind {
              Todo(true, _) | ScheduledTodo(true, _, _) => "- [x] "
              Todo(false, _) | ScheduledTodo(false, _, _) => "- [ ] "
              _ if kind.list_base() == NumberedList => "\{n}. "
              _ => "- "
            })
          } else {
            counts.clear()
            ""
          }
          let quote = if quoted && !inline { "> " } else { "" }
          item_indent = indent + " ".repeat(prefix.length())
          let continuation = "\n" + quote + item_indent
          lines.push(
            quote +
            indent +
            prefix +
            clipboard_plain_inline(runs).replace(old="\u2028", new=continuation) +
            (if inline {
              ""
            } else {
              kind.todo_due().map(clipboard_due_text).unwrap_or("")
            }),
          )
        }
      }
    }
  }
  walk(doc.blocks, false, "")
  lines.join("\n")
}

///|
pub extend Fragment with Eq::{equal, not_equal}

///|
pub extend Fragment with @debug.Debug::{to_repr}

///|
pub extend Fragment with ToJson::{to_json}

///|
pub extend Fragment with @json.FromJson::{from_json}
