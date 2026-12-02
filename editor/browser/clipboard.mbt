///|
#derive(FromJson, ToJson)
priv struct ClipboardRequest {
  kind : String
  internal : String
  html : String
  text : String
  plain : Bool
}

///|
#derive(ToJson, FromJson)
priv struct ClipboardReply {
  accepted : Bool
  internal : String
  html : String
  text : String
  images : Array[ClipboardImageRequest]
}

///|
#derive(ToJson, FromJson)
pub(all) struct ClipboardImageRequest {
  path : String
  owner : String
}

///|
let empty_clipboard_reply : ClipboardReply = {
  accepted: false,
  internal: "",
  html: "",
  text: "",
  images: [],
}

///|
#derive(FromJson)
priv struct ClipboardNode {
  tag : String
  text : String
  attrs : Map[String, String]
  children : Array[ClipboardNode]
}

///|
/// Only inert DOM parsing and bounded serialization live in browser interop.
/// Tag semantics, mark whitelists and fragment construction belong to MoonBit.
extern "js" fn clipboard_nodes(html : String, media : Bool) -> String =
  #|(html, media) => {
  #|  if (!html || html.length > (media ? 32 * 1024 * 1024 : 1048576)) return '';
  #|  try {
  #|    const template = document.createElement('template');
  #|    template.innerHTML = html;
  #|    let count = 0, mediaBytes = 0;
  #|    const colors = document.createElement('canvas').getContext('2d');
  #|    const visit = (node, depth) => {
  #|      if (++count > 20000 || depth > 64) throw new Error('Clipboard DOM limit');
  #|      if (node.nodeType === Node.TEXT_NODE) return { tag: '#text', text: node.data, attrs: {}, children: [] };
  #|      if (node.nodeType !== Node.ELEMENT_NODE) return null;
  #|      const attrs = {};
  #|      if (node.hasAttribute('data-lark-record-data')) return null;
  #|      for (const name of [
  #|        'type', 'checked', 'rowspan', 'colspan', 'href', 'alt', 'class', 'width', 'data-language',
  #|        'data-lark-html-role', 'data-lark-language', 'data-list', 'data-ace-table-col-widths',
  #|        'data-ourdocs-todo', 'data-checked', 'data-ourdocs-fragment', 'data-open-start', 'data-open-end',
  #|        'data-ourdocs-text-color', 'data-ourdocs-background-color', 'data-ourdocs-column-width',
  #|        'data-ourdocs-fill-column', 'data-ourdocs-list-paragraph', 'data-ourdocs-list-content',
  #|        'data-ourdocs-todo-due', 'data-ourdocs-nested-part',
  #|      ]) {
  #|        if (node.hasAttribute(name)) attrs[name] = node.getAttribute(name);
  #|      }
  #|      if (node.localName === 'img' && node.hasAttribute('data-lark-image-uri')) attrs['data-lark-image'] = 'true';
  #|      if (media && node.localName === 'img') {
  #|        const source = node.getAttribute('src') || '';
  #|        if (/^https:\/\//i.test(source) && source.length <= 4096) attrs.src = source;
  #|        else if (/^data:image\/(png|jpeg|webp);base64,/i.test(source) &&
  #|                 source.length <= 14 * 1024 * 1024 && mediaBytes + source.length <= 24 * 1024 * 1024) {
  #|          mediaBytes += source.length;
  #|          attrs.src = source;
  #|        }
  #|      }
  #|      for (const name of ['font-weight', 'font-style', 'white-space', 'text-decoration', 'text-decoration-line', 'color', 'background-color', 'text-align', 'vertical-align']) {
  #|        const value = node.style?.getPropertyValue(name);
  #|        if (value) {
  #|          if (colors && (name === 'color' || name === 'background-color')) { colors.fillStyle = '#000000'; colors.fillStyle = value; attrs[name] = colors.fillStyle; }
  #|          else attrs[name] = value;
  #|        }
  #|      }
  #|      return { tag: node.localName.toLowerCase(), text: '', attrs,
  #|        children: [...node.childNodes].map(child => visit(child, depth + 1)).filter(Boolean) };
  #|    };
  #|    return JSON.stringify([...template.content.childNodes].map(node => visit(node, 0)).filter(Boolean));
  #|  } catch { return ''; }
  #|}

///|
extern "js" fn bounded_clipboard_json(value : String) -> String =
  #|value => {
  #|  if (!value || value.length > 1048576) return '';
  #|  try {
  #|    const stack = [[JSON.parse(value), 0]];
  #|    let count = 0;
  #|    while (stack.length) {
  #|      const [node, depth] = stack.pop();
  #|      if (++count > 100000 || depth > 80) return '';
  #|      if (node && typeof node === 'object') {
  #|        for (const child of Object.values(node)) stack.push([child, depth + 1]);
  #|      }
  #|    }
  #|    return value;
  #|  } catch { return ''; }
  #|}

///|
fn html_fragment(
  html : String,
  image_sources? : Array[(String, String)],
) -> @core.Fragment? {
  let raw = clipboard_nodes(html, image_sources is Some(_))
  if raw.is_empty() {
    return None
  }
  let nodes : Array[ClipboardNode] = @json.from_json(@json.parse(raw)) catch {
    _ => return None
  }
  let own_fragment = nodes.any(node => {
    node.attrs.get("data-ourdocs-fragment") == Some("1")
  })
  let feishu = nodes.any(node => {
    node.attrs.get("data-lark-html-role") == Some("root")
  })
  fn restore_nested_table(node : ClipboardNode) -> ClipboardNode {
    let tag = match (node.tag, node.attrs.get("data-ourdocs-nested-part")) {
      ("div", Some("table")) => "table"
      ("blockquote", Some("tr")) => "tr"
      ("div", Some("th")) => "th"
      ("div", Some("td")) => "td"
      ("span", Some("col")) => "col"
      _ => node.tag
    }
    { ..node, tag, children: node.children.map(restore_nested_table), }
  }
  let nodes = if own_fragment { nodes.map(restore_nested_table) } else { nodes }
  let mut serial = 0
  fn id() -> String {
    let key = "html:\{serial}"
    serial += 1
    key
  }
  fn attr(node : ClipboardNode, key : String) -> String {
    node.attrs.get(key).unwrap_or("")
  }
  fn ignored(tag : String) -> Bool {
    [
      "script", "style", "template", "head", "meta", "link", "iframe", "object",
      "embed", "svg", "math", "input", "button", "select", "textarea",
    ].contains(tag)
  }
  fn feishu_image(node : ClipboardNode) -> Bool {
    feishu && node.tag == "img" && attr(node, "data-lark-image") == "true"
  }
  fn image_alt(node : ClipboardNode) -> String {
    let alt = attr(node, "alt").replace_all(old="\u0000", new="")
    if alt.is_empty() {
      "[Image]"
    } else {
      alt[:alt.length().min(1000)].to_owned()
    }
  }
  fn importable_image(node : ClipboardNode) -> Bool {
    image_sources is Some(_) &&
    node.tag == "img" &&
    (!attr(node, "src").is_empty() || feishu_image(node))
  }
  fn contains_image(node : ClipboardNode) -> Bool {
    !ignored(node.tag) &&
    (importable_image(node) || node.children.any(contains_image))
  }
  fn block_tag(tag : String) -> Bool {
    [
      "p", "div", "ol", "ul", "blockquote", "h1", "h2", "h3", "h4", "h5", "h6", "pre",
      "section", "article", "table", "tbody", "thead", "tfoot", "tr", "hr",
    ].contains(tag)
  }
  fn contains_blocks(node : ClipboardNode) -> Bool {
    !ignored(node.tag) &&
    (
      importable_image(node) ||
      block_tag(node.tag) ||
      node.children.any(contains_blocks)
    )
  }
  fn marks(
    node : ClipboardNode,
    previous : Array[@core.Mark],
  ) -> Array[@core.Mark] {
    let result = previous.copy()
    if ["b", "strong"].contains(node.tag) ||
      ["bold", "bolder", "600", "700", "800", "900"].contains(
        attr(node, "font-weight"),
      ) {
      result.push(Bold)
    }
    if ["i", "em"].contains(node.tag) ||
      ["italic", "oblique"].contains(attr(node, "font-style")) {
      result.push(Italic)
    }
    if node.tag == "code" {
      result.push(Code)
    }
    if node.tag == "u" ||
      attr(node, "text-decoration").contains("underline") ||
      attr(node, "text-decoration-line").contains("underline") {
      result.push(Underline)
    }
    let foreground = match
      @core.TextColor::from_key(attr(node, "data-ourdocs-text-color")) {
      Some(color) => Some(color)
      None => @core.TextColor::from_css(attr(node, "color"))
    }
    let background_color = match
      @core.BackgroundColor::from_key(
        attr(node, "data-ourdocs-background-color"),
      ) {
      Some(color) => Some(color)
      None => @core.BackgroundColor::from_css(attr(node, "background-color"))
    }
    // Explicit unsupported CSS colors return to the product default; they are
    // never silently approximated or allowed to retain a parent's color.
    for background in [false, true] {
      let explicit = if background {
        !attr(node, "background-color").is_empty() ||
        !attr(node, "data-ourdocs-background-color").is_empty()
      } else {
        !attr(node, "color").is_empty() ||
        !attr(node, "data-ourdocs-text-color").is_empty()
      }
      if explicit {
        for i = result.length() - 1; i >= 0; i = i - 1 {
          if (background && result[i] is Background(_)) ||
            (!background && result[i] is Foreground(_)) {
            result.remove(i) |> ignore
          }
        }
      }
    }
    for
      mark in [
        foreground.map(color => @core.Mark::Foreground(color)),
        background_color.map(color => @core.Mark::Background(color)),
      ] {
      if mark is Some(mark) {
        let background = mark is Background(_)
        for i = result.length() - 1; i >= 0; i = i - 1 {
          if (background && result[i] is Background(_)) ||
            (!background && result[i] is Foreground(_)) {
            result.remove(i) |> ignore
          }
        }
        result.push(mark)
      }
    }
    if node.tag == "a" && @core.safe_link(attr(node, "href")) {
      result.push(Link(attr(node, "href")))
    }
    result
  }
  fn preserve(node : ClipboardNode, previous : Bool) -> Bool {
    previous ||
    ["pre", "code"].contains(node.tag) ||
    ["pre", "pre-wrap", "break-spaces"].contains(attr(node, "white-space"))
  }
  fn append(
    runs : Array[@core.Run],
    text : String,
    marked : Array[@core.Mark],
    pre : Bool,
  ) {
    let builder = StringBuilder()
    let mut space = runs
      .last()
      .map(run => run.text.has_suffix(" "))
      .unwrap_or(true)
    for ch in text.iter() {
      if !pre && [' ', '\n', '\r', '\t', '\u000C'].contains(ch) {
        if !space {
          builder.write_char(' ')
          space = true
        }
      } else {
        builder.write_char(ch)
        space = false
      }
    }
    let value = builder
      .to_string()
      .replace_all(old="\r\n", new="\u2028")
      .replace_all(old="\r", new="\u2028")
      .replace_all(old="\n", new="\u2028")
    if !value.is_empty() {
      runs.push({ text: value, marks: marked.copy(), })
    }
  }
  fn inline(
    nodes : Array[ClipboardNode],
    runs : Array[@core.Run],
    marked : Array[@core.Mark],
    pre : Bool,
  ) {
    for node in nodes {
      if ignored(node.tag) || ["ol", "ul"].contains(node.tag) {
        continue
      }
      if node.tag == "#text" {
        append(runs, node.text, marked, pre)
      } else if node.tag == "br" {
        runs.push({ text: "\u2028", marks: marked.copy(), })
      } else if node.tag == "img" {
        append(
          runs,
          if feishu_image(node) {
            image_alt(node)
          } else {
            attr(node, "alt")
          },
          marked,
          pre,
        )
      } else {
        let block = ["p", "div", "h1", "h2", "h3", "h4", "h5", "h6", "pre"].contains(
          node.tag,
        )
        if block &&
          !runs.is_empty() &&
          !runs.last().unwrap().text.has_suffix("\u2028") {
          runs.push({ text: "\u2028", marks: [], })
        }
        inline(node.children, runs, marks(node, marked), preserve(node, pre))
      }
    }
  }
  fn feishu_list_child(node : ClipboardNode) -> ClipboardNode {
    if node.children.get(0) is Some(first) &&
      first.tag == "#text" &&
      first.text.has_prefix("\u00a0\u00a0") {
      {
        ..node,
        children: [
          { ..first, text: first.text[2:].to_owned(), },
          ..node.children[1:],
        ],
      }
    } else {
      node
    }
  }
  fn list(
    node : ClipboardNode,
    depth : Int32,
    pre : Bool,
    inherited : Array[@core.Mark],
    flow : (Array[ClipboardNode], Bool, @core.TextKind, Array[@core.Mark]) -> Array[
      @core.Block,
    ],
    preserve_blocks : Bool,
  ) -> Array[@core.Block] {
    let out : Array[@core.Block] = []
    let kind : @core.TextKind = (if node.tag == "ol" {
      @core.NumberedList
    } else {
      @core.BulletedList
    }).with_list_depth(depth.min(@core.max_list_depth))
    for child in node.children {
      if child.tag != "li" {
        if preserve_blocks &&
          !ignored(child.tag) &&
          (child.tag != "#text" || !child.text.trim().is_empty()) {
          out.append(
            flow([feishu_list_child(child)], pre, Paragraph, inherited),
          )
        }
        continue
      }
      // Read task state only from the item's own content, never a nested list.
      fn checkbox(nodes : Array[ClipboardNode]) -> ClipboardNode? {
        for item in nodes {
          if ["ol", "ul"].contains(item.tag) ||
            (own_fragment && attr(item, "data-ourdocs-list-content") == "true") {
            continue
          }
          if item.tag == "input" && attr(item, "type") == "checkbox" {
            return Some(item)
          }
          if checkbox(item.children) is Some(found) {
            return Some(found)
          }
        }
        None
      }
      let box = checkbox(child.children)
      let list_type = if feishu { attr(child, "data-list") } else { "" }
      let is_todo = attr(child, "data-ourdocs-todo") == "true" ||
        box is Some(_) ||
        ["check", "done"].contains(list_type)
      let due_index = if own_fragment && is_todo {
        child.children.search_by(node => {
          node.tag == "time" && node.attrs.contains("data-ourdocs-todo-due")
        })
      } else {
        None
      }
      let due = due_index.bind(index => {
        let raw = attr(child.children[index], "data-ourdocs-todo-due")
        if raw.length() > 512 {
          return None
        }
        let due : @core.TodoDue = @json.from_json(@json.parse(raw)) catch {
          _ => return None
        }
        if due.valid() {
          Some(due)
        } else {
          None
        }
      })
      let kind = if is_todo {
        @core.todo_kind(
          attr(child, "data-checked") == "true" ||
          list_type == "done" ||
          box.map(node => node.attrs.contains("checked")).unwrap_or(false),
          depth.min(@core.max_list_depth),
          due,
        )
      } else {
        kind
      }
      let owner = id()
      let owned : Array[@core.Block] = []
      let runs : Array[@core.Run] = []
      let mut emitted = false
      let mut after_children = false
      fn flush() {
        if !emitted || !runs.is_empty() {
          let value = if !own_fragment &&
            runs.length() == 1 &&
            runs[0].text == "\u2028" {
            []
          } else {
            runs.copy()
          }
          out.push(
            Text(
              if emitted {
                id()
              } else {
                owner
              },
              if after_children {
                @core.Paragraph
              } else {
                kind
              },
              value,
            ),
          )
          runs.clear()
          emitted = true
        }
      }
      fn contains_list(node : ClipboardNode) -> Bool {
        ["ol", "ul"].contains(node.tag) || node.children.any(contains_list)
      }
      // Browser-generated wrappers may contain a child list. Lift that list
      // out of the item's inline content without interpreting foreign styles.
      fn content(
        nodes : Array[ClipboardNode],
        marked : Array[@core.Mark],
        pre : Bool,
      ) {
        for node in nodes {
          if own_fragment &&
            node.tag == "span" &&
            attr(node, "data-ourdocs-list-paragraph") == "true" &&
            node.children.get(0).map(child => child.tag) == Some("br") {
            flush()
            let body : Array[@core.Run] = []
            inline(
              node.children[1:].to_owned(),
              body,
              marks(node, marked),
              preserve(node, pre),
            )
            owned.push(Text(id(), Paragraph, body))
          } else if own_fragment &&
            node.tag == "div" &&
            attr(node, "data-ourdocs-list-content") == "true" {
            flush()
            owned.append(
              flow(
                node.children,
                preserve(node, pre),
                Paragraph,
                marks(node, marked),
              ),
            )
          } else if ["ol", "ul"].contains(node.tag) {
            flush()
            if feishu {
              // Feishu places non-list child blocks directly in its nested list.
              let children = node.children.filter(item => {
                !ignored(item.tag) &&
                (item.tag != "#text" || !item.text.trim().is_empty())
              })
              let first_item = children
                .search_by(item => item.tag == "li")
                .unwrap_or(children.length())
              let nested_pre = preserve(node, pre)
              let nested_marks = marks(node, marked)
              if children[first_item:].iter().any(item => item.tag != "li") {
                // Keep interleaved blocks and items in one content area so
                // the list model does not move the blocks ahead of the items.
                owned.append(
                  list(node, 0, nested_pre, nested_marks, flow, true),
                )
                after_children = true
                continue
              }
              if first_item > 0 {
                owned.append(
                  flow(
                    children[:first_item].to_owned().map(feishu_list_child),
                    nested_pre,
                    Paragraph,
                    nested_marks,
                  ),
                )
              }
            }
            out.append(
              list(node, depth + 1, pre, marks(node, marked), flow, false),
            )
            after_children = true
          } else if feishu && contains_image(node) {
            flush()
            owned.append(flow([node], preserve(node, pre), Paragraph, marked))
          } else if !ignored(node.tag) && contains_list(node) {
            content(node.children, marks(node, marked), preserve(node, pre))
          } else {
            inline([node], runs, marked, pre)
          }
        }
      }
      let children = child.children
      let children = if due is Some(_) && due_index is Some(index) {
        [..children[:index], ..children[index + 1:]]
      } else {
        children
      }
      content(children, marks(child, inherited), preserve(child, pre))
      flush()
      if !owned.is_empty() {
        out.push(Quote(@core.list_content_id(owner), owned))
      }
    }
    out
  }
  fn flow(
    nodes : Array[ClipboardNode],
    pre : Bool,
    default_kind : @core.TextKind,
    inherited : Array[@core.Mark],
  ) -> Array[@core.Block] {
    let out : Array[@core.Block] = []
    let runs : Array[@core.Run] = []
    fn flush() {
      if !runs.is_empty() {
        out.push(Text(id(), default_kind, runs.copy()))
        runs.clear()
      }
    }
    for node in nodes {
      if ignored(node.tag) {
        continue
      }
      if importable_image(node) && image_sources is Some(sources) {
        flush()
        if sources.length() >= 16 {
          out.push(@core.Block::paragraph(id(), image_alt(node)))
          continue
        }
        let number = sources.length().to_string()
        let slot = "att-" + "0".repeat(32 - number.length()) + number
        sources.push((slot, attr(node, "src")))
        out.push(
          Text(id(), Image(@core.ImageAttributes::new(slot, image_alt(node))), []),
        )
      } else if ["ol", "ul"].contains(node.tag) {
        flush()
        out.append(
          list(
            node,
            0,
            preserve(node, pre),
            marks(node, inherited),
            flow,
            false,
          ),
        )
      } else if node.tag == "table" {
        flush()
        let table = id()
        let row_nodes = []
        let column_nodes = []
        fn collect(nodes : Array[ClipboardNode]) {
          for child in nodes {
            if child.tag == "tr" {
              row_nodes.push(child)
            } else if child.tag == "col" {
              column_nodes.push(child)
            } else if child.tag != "table" {
              collect(child.children)
            }
          }
        }
        collect(node.children)
        let row_nodes = row_nodes[:row_nodes.length().min(200)].to_owned()
        let positions : Array[(Int32, Int32, Int32, Int32, ClipboardNode)] = []
        let occupied : Set[String] = Set([])
        let mut count = 0
        fn span(node : ClipboardNode, name : String, maximum : Int32) -> Int32 {
          let raw = attr(node, name)
          let mut value = 0
          if raw.is_empty() {
            return 1
          }
          for ch in raw {
            if ch < '0' || ch > '9' {
              return 1
            }
            value = (value * 10 + ch.to_int() - 48).min(maximum)
          }
          value.max(1).min(maximum)
        }
        for r, row in row_nodes {
          let mut c = 0
          for
            node in row.children.filter(cell => {
              cell.tag == "td" || cell.tag == "th"
            }) {
            while occupied.contains(r.to_string() + ":" + c.to_string()) {
              c += 1
            }
            if c >= 32 {
              break
            }
            let rs = span(node, "rowspan", row_nodes.length() - r)
            let cs = span(node, "colspan", 32 - c)
            positions.push((r, c, rs, cs, node))
            for ri in r..<(r + rs) {
              for ci in c..<(c + cs) {
                occupied.add(ri.to_string() + ":" + ci.to_string())
              }
            }
            count = count.max(c + cs)
            c += cs
          }
        }
        if count > 0 && !row_nodes.is_empty() {
          let rows = row_nodes.map(_ => id())
          let feishu_widths = if feishu {
            attr(node, "data-ace-table-col-widths")
            .split(";")
            .iter()
            .take(32)
            .map(width => width.to_owned())
            .to_array()
          } else {
            []
          }
          let columns = Array::makei(count, index => {
            let raw = column_nodes
              .get(index)
              .map(node => attr(node, "data-ourdocs-column-width"))
              .unwrap_or("")
            let raw = if raw.is_empty() && feishu {
              let width = column_nodes
                .get(index)
                .map(node => attr(node, "width"))
                .unwrap_or("")
              if width.is_empty() {
                feishu_widths.get(index).unwrap_or("")
              } else {
                width
              }
            } else {
              raw
            }
            let mut width = 0
            let mut valid = !raw.is_empty() && raw.length() <= 4
            for ch in raw {
              if ch < '0' || ch > '9' {
                valid = false
                break
              }
              width = width * 10 + ch.to_int() - 48
            }
            @core.TableColumn::{
              id: id(),
              width: if valid && width >= 80 && width <= 1600 {
                width
              } else {
                @core.default_table_column_width
              },
            }
          })
          let fill_column = columns
            .mapi((index, column) => (index, column))
            .iter()
            .find_first(pair => {
              column_nodes
              .get(pair.0)
              .map(node => attr(node, "data-ourdocs-fill-column") == "true")
              .unwrap_or(false)
            })
            .map(pair => pair.1.id)
          let cells = Map([])
          let merges = []
          let cell_styles : Map[String, @core.CellStyle] = Map([])
          for (r, c, rs, cs, node) in positions {
            let blocks = flow(
              node.children,
              false,
              Paragraph,
              marks(node, inherited),
            )
            let cell = @core.table_cell_id(table, rows[r], columns[c].id)
            cells[cell] = if blocks.is_empty() {
              [@core.Block::paragraph(id(), "")]
            } else {
              blocks
            }
            if feishu {
              let horizontal : @core.CellAlignment = match
                attr(node, "text-align") {
                "center" => Center
                "right" | "end" => Right
                _ => Left
              }
              let vertical : @core.CellVerticalAlignment = match
                attr(node, "vertical-align") {
                "middle" => Middle
                "bottom" => Bottom
                _ => Top
              }
              if horizontal != Left || vertical != Top {
                cell_styles[cell] = { horizontal, vertical, }
              }
            }
            if rs > 1 || cs > 1 {
              merges.push(@core.TableMerge::{
                rows: rows[r:r + rs].to_owned(),
                columns: columns[c:c + cs].map(column => column.id),
              })
            }
          }
          out.push(
            @core.Table(table, {
              rows,
              columns,
              cells,
              merges,
              header_row: row_nodes[0].children.any(cell => cell.tag == "th"),
              header_column: false,
              fill_column,
              alignment: Left,
              cell_styles,
              row_heights: Map([]),
            }),
          )
        }
      } else if node.tag == "blockquote" {
        flush()
        let blocks = flow(
          node.children,
          preserve(node, pre),
          @core.Paragraph,
          marks(node, inherited),
        )
        if !blocks.is_empty() {
          out.push(Quote(id(), blocks))
        }
      } else if node.tag == "hr" {
        flush()
        out.push(Text(id(), Divider, []))
      } else if node.tag == "pre" {
        flush()
        fn source(nodes : Array[ClipboardNode]) -> String {
          nodes
          .map(node => {
            if node.tag == "#text" {
              node.text
            } else if node.tag == "br" {
              "\n"
            } else {
              source(node.children)
            }
          })
          .join("")
        }
        let language = node.children
          .iter()
          .find_first(child => child.tag == "code")
          .map(child => {
            let name = attr(child, "class")
              .split(" ")
              .iter()
              .find_first(name => name.has_prefix("language-"))
              .map(name => name[9:].to_owned())
              .unwrap_or("")
            if feishu && name.is_empty() {
              attr(child, "data-lark-language")
            } else {
              name
            }
          })
          .unwrap_or("text")
        let language = @core.normalize_code_language(language).unwrap_or("text")
        let text = source(node.children)
          .replace_all(old="\r\n", new="\n")
          .replace_all(old="\r", new="\n")
        out.push(
          Text(
            id(),
            CodeBlock(language),
            if text.is_empty() {
              []
            } else {
              [{ text, marks: [], }]
            },
          ),
        )
      } else if block_tag(node.tag) {
        flush()
        let kind : @core.TextKind = match node.tag {
          "h1" => Heading(1)
          "h2" => Heading(2)
          "h3" => Heading(3)
          "h4" | "h5" | "h6" => Heading(4)
          _ => Paragraph
        }
        let children = if node.tag == "tr" {
          let cells : Array[@core.Run] = []
          let mut cell_count = 0
          for cell in node.children {
            if ["td", "th"].contains(cell.tag) {
              if cell_count > 0 {
                cells.push({ text: "\t", marks: [], })
              }
              cell_count += 1
              let content : @core.Document = {
                blocks: flow(
                  cell.children,
                  preserve(cell, pre),
                  @core.Paragraph,
                  marks(cell, marks(node, inherited)),
                ),
              }
              for index, leaf in content.leaves() {
                if index > 0 {
                  cells.push({ text: "\u2028", marks: [], })
                }
                cells.append(leaf.runs)
              }
            }
          }
          [@core.Text(id(), kind, cells)]
        } else {
          flow(node.children, preserve(node, pre), kind, marks(node, inherited))
        }
        let children = if !own_fragment &&
          ["p", "div", "h1", "h2", "h3", "h4", "h5", "h6"].contains(node.tag) &&
          children is [Text(key, child_kind, [{ text: "\u2028", .. }])] {
          [@core.Text(key, child_kind, [])]
        } else {
          children
        }
        if children.is_empty() &&
          ["p", "div", "pre", "h1", "h2", "h3", "h4", "h5", "h6"].contains(
            node.tag,
          ) {
          out.push(Text(id(), kind, []))
        } else {
          out.append(children)
        }
      } else if contains_blocks(node) {
        flush()
        out.append(
          flow(
            node.children,
            preserve(node, pre),
            default_kind,
            marks(node, inherited),
          ),
        )
      } else {
        inline([node], runs, inherited, pre)
      }
    }
    flush()
    out
  }
  let blocks = flow(nodes, false, @core.Paragraph, [])
  let mut open_start = false
  let mut open_end = false
  let meaningful = nodes.filter(node => {
    !ignored(node.tag) && !(node.tag == "#text" && node.text.trim().is_empty())
  })
  if meaningful.length() == 1 &&
    attr(meaningful[0], "data-ourdocs-fragment") == "1" {
    open_start = attr(meaningful[0], "data-open-start") == "true"
    open_end = attr(meaningful[0], "data-open-end") == "true"
  } else if !nodes.any(contains_blocks) {
    open_start = true
    open_end = true
  }
  let document = @core.Document::{ blocks, }.copy().normalize_lists()
  let fragment : @core.Fragment = {
    version: 1,
    blocks: document.blocks,
    open_start,
    open_end,
  }
  if fragment.validate() {
    Some(fragment)
  } else {
    None
  }
}

///|
/// All clipboard hosts share the bounded fragment parser and image policy.
pub fn decode_clipboard_fragment(
  internal : String,
  html : String,
  plain~ : Bool = false,
) -> @core.Fragment? {
  let mut fragment : @core.Fragment? = None
  if !plain {
    let raw = bounded_clipboard_json(internal)
    if !raw.is_empty() {
      fragment = try {
        let fragment : @core.Fragment = @json.from_json(@json.parse(raw))
        if fragment.validate() {
          Some(fragment)
        } else {
          None
        }
      } catch {
        _ => None
      }
    }
    if fragment is None {
      fragment = html_fragment(html)
    }
  }
  fragment
}

///|
pub(all) enum ClipboardImageSource {
  ClipboardFile(ImageFile)
  RemoteImage(String)
}

///|
pub(all) enum ClipboardDestination {
  TextSelection(Bytes, Bytes)
  TableCells(String, Array[String], Array[String])
}

///|
pub(all) struct ClipboardContent {
  fragment : @core.Fragment
  images : Array[(String, ClipboardImageSource)]?
}

///|
fn decode_clipboard_content(
  internal : String,
  html : String,
  files : Array[ImageFile],
  rich_images : Bool,
) -> ClipboardContent? {
  if decode_clipboard_fragment(internal, "") is Some(fragment) {
    return Some({ fragment, images: None, })
  }
  if rich_images &&
    decode_clipboard_images(html, files) is Some((fragment, sources)) {
    return Some({ fragment, images: Some(sources), })
  }
  html_fragment(html).map(fragment => { fragment, images: None, })
}

///|
fn decode_clipboard_images(
  html : String,
  files : Array[ImageFile],
) -> (@core.Fragment, Array[(String, ClipboardImageSource)])? {
  guard html.contains("<img") || html.contains("<IMG") else { return None }
  let sources : Array[(String, String)] = []
  guard html_fragment(html, image_sources=sources) is Some(fragment) &&
    !sources.is_empty() else {
    return None
  }
  let matched_files = files.length() == sources.length()
  let inputs : Array[(String, ClipboardImageSource)] = []
  for index, source in sources {
    let (slot, url) = source
    let inline = clipboard_data_image(url)
    if inline.get(0) is Some(file) {
      inputs.push((slot, ClipboardFile(file)))
    } else if matched_files {
      inputs.push((slot, ClipboardFile(files[index])))
    } else if url.has_prefix("https://") {
      inputs.push((slot, RemoteImage(url)))
    }
  }
  Some((fragment, inputs))
}

///|
extern "js" fn clipboard_data_image(source : String) -> FixedArray[ImageFile] =
  #|source => {
  #|  const format = /^data:image\/(png|jpeg|webp);base64,/i.exec(source);
  #|  if (!format) return [];
  #|  try {
  #|    const bytes = Uint8Array.from(atob(source.slice(format[0].length)), byte => byte.charCodeAt(0));
  #|    if (!bytes.length || bytes.length > 10485760) return [];
  #|    const extension = format[1].toLowerCase();
  #|    return [new File([bytes], 'clipboard-image.' + extension, { type: 'image/' + extension })];
  #|  } catch { return []; }
  #|}

///|
pub fn resolve_clipboard_images(
  fragment : @core.Fragment,
  imported : Map[String, @core.ImageAttributes],
) -> @core.Fragment {
  fn images(blocks : Array[@core.Block]) -> Array[@core.Block] {
    blocks.map(block => {
      match block {
        Quote(id, children) => Quote(id, images(children))
        Table(id, data) => Table(id, data.map_cells(id, images))
        Text(id, Image(attrs), _) =>
          match imported.get(attrs.attachment_id) {
            Some(image) => Text(id, Image({ ..image, alt: attrs.alt, }), [])
            None => @core.Block::paragraph(id, attrs.alt)
          }
        _ => block
      }
    })
  }
  { ..fragment, blocks: images(fragment.blocks), }
}

///|
pub fn safe_clipboard_fragment(
  fragment : @core.Fragment,
  document : @core.Document,
) -> @core.Fragment {
  let allowed : Set[String] = Set([])
  for leaf in document.leaves() {
    if leaf.kind is Image(attrs) {
      allowed.add(attrs.attachment_id)
    }
  }
  fn safe_images(blocks : Array[@core.Block]) -> Array[@core.Block] {
    blocks.map(block => {
      match block {
        Quote(id, children) => Quote(id, safe_images(children))
        Table(id, data) => Table(id, data.map_cells(id, safe_images))
        Text(id, Image(attrs), _) if !allowed.contains(attrs.attachment_id) =>
          @core.Block::paragraph(id, attrs.alt)
        _ => block
      }
    })
  }
  { ..fragment, blocks: safe_images(fragment.blocks), }
}

///|
pub fn encode_clipboard_fragment(
  fragment : @core.Fragment,
  clipboard_image~ : (String) -> ClipboardImageRequest? = _ => None,
  omit_large_formats~ : Bool = false,
) -> String {
  let empty = empty_clipboard_reply
  if !fragment.validate() {
    return empty.to_json().stringify()
  }
  let internal = fragment.to_json().stringify()
  let text = fragment.plain_text()
  let images : Array[ClipboardImageRequest] = []
  let slots : Map[String, Int32] = Map([])
  let html = fragment.html(image_slot=attrs => {
    let attachment = attrs.attachment_id
    if slots.get(attachment) is Some(slot) {
      return Some(slot)
    }
    clipboard_image(attachment).map(image => {
      let slot = images.length()
      images.push(image)
      slots[attachment] = slot
      slot
    })
  })
  let internal_fits = internal.length() <= @core.clipboard_limit
  let html_fits = html.length() <= @core.clipboard_limit
  if text.length() > @core.clipboard_limit ||
    (!omit_large_formats && (!internal_fits || !html_fits)) {
    return empty.to_json().stringify()
  }
  ClipboardReply::{
    accepted: true,
    internal: if internal_fits {
      internal
    } else {
      ""
    },
    html: if html_fits {
      html
    } else {
      ""
    },
    text,
    images: if html_fits {
      images
    } else {
      []
    },
  }
  .to_json()
  .stringify()
}

///|
fn clipboard_request(
  session : @collab.Session,
  raw : String,
  clipboard_image~ : (String) -> ClipboardImageRequest? = _ => None,
) -> String {
  let empty = empty_clipboard_reply
  let request : ClipboardRequest = @json.from_json(@json.parse(raw)) catch {
    _ => return empty.to_json().stringify()
  }
  let view = session.view()
  if request.kind == "copy" || request.kind == "cut" {
    return view.snapshot
      .fragment()
      .map(fragment => {
        encode_clipboard_fragment(
          fragment,
          clipboard_image=if request.kind == "copy" {
            clipboard_image
          } else {
            _ => None
          },
          omit_large_formats=true,
        )
      })
      .unwrap_or_else(() => empty.to_json().stringify())
  }
  if request.kind != "paste" || view.read_only || view.composing {
    return empty.to_json().stringify()
  }
  let fragment = decode_clipboard_fragment(
    request.internal,
    request.html,
    plain=request.plain,
  )
  if fragment is Some(fragment) {
    session.dispatch(
      PasteFragment(safe_clipboard_fragment(fragment, view.snapshot.document)),
    )
  } else if !request.text.is_empty() &&
    request.text.length() <= @core.clipboard_limit {
    session.dispatch(PasteText(request.text))
  } else {
    return empty.to_json().stringify()
  }
  { ..empty, accepted: true, }.to_json().stringify()
}

///|
extend ClipboardReply with ToJson::{to_json}

///|
extend ClipboardRequest with ToJson::{to_json}
