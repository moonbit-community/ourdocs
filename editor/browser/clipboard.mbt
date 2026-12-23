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
  options : PasteOptions?
}

///|
#derive(Eq, FromJson, ToJson)
pub(all) struct PasteOptions {
  token : Int32
  offset : Int32
  plain : Bool
  markdown : Bool
}

///|
fn notify_paste_options(id : String, options : PasteOptions?) -> Unit {
  let event : InputEvent = {
    kind: "paste-options",
    start: 0,
    end: 0,
    text: "",
    anchor: 0,
    focus: 0,
    inside_code: None,
    empty_code_side: None,
    paste_options: options,
  }
  notify_input_event(id, @json.ToJson::to_json(event).stringify())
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
  options: None,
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
  #|    const word = /\b(?:urn:schemas-microsoft-com:office:word\b|mso-list\s*:|mso-application\s+progid=['"]?Word\.Document\b|class=['"]?Mso(?:Normal|TableGrid)\b)/i.test(html);
  #|    const officeLists = new Map();
  #|    const declaration = (style, name) => (style.match(new RegExp('(?:^|;)\\s*' + name + '\\s*:\\s*([^;]*)', 'i'))?.[1] || '').trim();
  #|    if (word) {
  #|      for (const node of template.content.querySelectorAll('style')) {
  #|        for (const rule of node.textContent.matchAll(/@list\s+(l\d+):level([1-9])\s*\{([^{}]*)\}/gi)) {
  #|          officeLists.set(rule[1].toLowerCase() + ':' + rule[2],
  #|            /^bullet$/i.test(declaration(rule[3], 'mso-level-number-format')) ? 'ul' : 'ol');
  #|        }
  #|      }
  #|    }
  #|    // Keep the Office list definitions from the context, but copy only the marked selection.
  #|    const start = html.indexOf('<!--StartFragment-->');
  #|    const end = start < 0 ? -1 : html.indexOf('<!--EndFragment-->', start);
  #|    if (word && start >= 0 && end > start) {
  #|      const comments = document.createTreeWalker(template.content, NodeFilter.SHOW_COMMENT);
  #|      let first, last;
  #|      while (comments.nextNode()) {
  #|        const comment = comments.currentNode;
  #|        if (comment.data === 'StartFragment' && !first) first = comment;
  #|        if (comment.data === 'EndFragment' && first) { last = comment; break; }
  #|      }
  #|      // Copy whole siblings so table rows keep the context provided by the browser.
  #|      if (first && last && first.parentNode === last.parentNode &&
  #|          !['tbody', 'thead', 'tfoot', 'tr', 'td', 'th', 'table'].includes(first.parentNode.localName)) {
  #|        const range = document.createRange();
  #|        range.setStartAfter(first);
  #|        range.setEndBefore(last);
  #|        template.content.replaceChildren(range.cloneContents());
  #|      }
  #|    }
  #|    const imageShapes = new Set();
  #|    if (word) {
  #|      for (const image of template.content.querySelectorAll('img')) {
  #|        for (const id of (image.getAttribute('v:shapes') || '').trim().split(/\s+/)) {
  #|          if (id) imageShapes.add(id);
  #|        }
  #|      }
  #|    }
  #|    let count = 0, mediaBytes = 0;
  #|    const colors = document.createElement('canvas').getContext('2d');
  #|    const visit = (node, depth) => {
  #|      if (++count > 20000 || depth > 64) throw new Error('Clipboard DOM limit');
  #|      if (node.nodeType === Node.TEXT_NODE) return { tag: '#text', text: node.data, attrs: {}, children: [] };
  #|      if (node.nodeType !== Node.ELEMENT_NODE) return null;
  #|      let tag = node.localName;
  #|      const attrs = {};
  #|      if (node.hasAttribute('data-lark-record-data')) return null;
  #|      for (const name of [
  #|        'type', 'checked', 'rowspan', 'colspan', 'span', 'href', 'alt', 'class', 'align', 'data-language',
  #|        'data-lark-html-role', 'data-lark-language', 'data-list', 'data-ace-table-col-widths',
  #|        'data-ourdocs-todo', 'data-checked', 'data-ourdocs-fragment', 'data-open-start', 'data-open-end',
  #|        'data-ourdocs-text-color', 'data-ourdocs-background-color', 'data-ourdocs-column-width',
  #|        'data-ourdocs-math',
  #|        'data-ourdocs-fill-column', 'data-ourdocs-list-paragraph', 'data-ourdocs-list-content',
  #|        'data-ourdocs-todo-due', 'data-ourdocs-nested-part',
  #|      ]) {
  #|        if (node.hasAttribute(name)) attrs[name] = node.getAttribute(name);
  #|      }
  #|      if (node.localName === 'img' && node.hasAttribute('data-lark-image-uri')) attrs['data-lark-image'] = 'true';
  #|      if (word) {
  #|        if (tag === 'xml' || tag === 'v:shapetype' ||
  #|            (tag === 'o:p' && !node.textContent.trim())) return null;
  #|        const style = node.getAttribute('style') || '';
  #|        const list = declaration(style, 'mso-list');
  #|        if (/^ignore$/i.test(list)) return null;
  #|        const item = /^(l\d+)\s+level([1-9])(?:\s+(lfo\d+))?$/i.exec(list);
  #|        if (item && /^(p|div|h[1-6])$/.test(tag)) {
  #|          const [, id, level, instance] = item.map(value => value?.toLowerCase());
  #|          let marker = node.firstElementChild;
  #|          for (let i = 0; marker?.localName === 'span' && i < 8; i++, marker = marker.firstElementChild) {
  #|            if (/^ignore$/i.test(declaration(marker.getAttribute('style') || '', 'mso-list'))) break;
  #|          }
  #|          const label = marker?.localName === 'span' &&
  #|            /^ignore$/i.test(declaration(marker.getAttribute('style') || '', 'mso-list')) ?
  #|            marker.textContent.trim().slice(0, 32) : '';
  #|          attrs['office-list'] = instance || id;
  #|          attrs['office-level'] = level;
  #|          attrs['office-kind'] = officeLists.get(id + ':' + level) ||
  #|            (/^(?:\(?[0-9a-z]+[.)]|[0-9]+(?:\.[0-9]+)+)/i.test(label) ? 'ol' : 'ul');
  #|        }
  #|        if (attrs['office-list'] || /\bMsoListParagraphCxSp(?:Middle|Last)\b/i.test(attrs.class || '')) {
  #|          attrs['office-indent'] = node.style?.marginLeft || '';
  #|        }
  #|        if (tag === 'v:imagedata') {
  #|          if (imageShapes.has(node.parentElement?.id)) return null;
  #|          tag = 'img';
  #|          attrs.alt = node.getAttribute('o:title') || node.parentElement?.getAttribute('alt') || '';
  #|        }
  #|        if (tag === 'img') attrs['office-image'] = 'true';
  #|      }
  #|      if (media && tag === 'img') {
  #|        const source = node.getAttribute('src') || '';
  #|        if (/^https:\/\//i.test(source) && source.length <= 4096) attrs.src = 'https://' + source.slice(8);
  #|        else if (/^data:image\/(png|jpeg|webp);base64,/i.test(source) &&
  #|                 source.length <= 14 * 1024 * 1024 && mediaBytes + source.length <= 24 * 1024 * 1024) {
  #|          mediaBytes += source.length;
  #|          attrs.src = source;
  #|        }
  #|      }
  #|      if (['table', 'col', 'td', 'th'].includes(tag)) {
  #|        const width = (node.style?.width || node.getAttribute('width') || '').trim();
  #|        const size = /^(\d{1,4}(?:\.\d{1,4})?)(px|pt|in|cm|mm|%)?$/i.exec(width);
  #|        if (size) {
  #|          const unit = size[2]?.toLowerCase();
  #|          const value = Number(size[1]);
  #|          if (unit === '%') attrs['width-percent'] = String(Math.round(value * 100));
  #|          else attrs.width = String(Math.round(value * ({ pt: 96/72, in: 96, cm: 96/2.54, mm: 96/25.4 }[unit] || 1)));
  #|        }
  #|        attrs.valign = node.getAttribute('valign') || '';
  #|      }
  #|      for (const name of ['font-weight', 'font-style', 'white-space', 'text-decoration', 'text-decoration-line', 'color', 'background-color', 'text-align', 'vertical-align']) {
  #|        const value = node.style?.getPropertyValue(name) ||
  #|          (word && name === 'background-color' && declaration(node.getAttribute('style') || '', 'mso-highlight'));
  #|        if (value) {
  #|          if (colors && (name === 'color' || name === 'background-color')) { colors.fillStyle = '#000000'; colors.fillStyle = value; attrs[name] = colors.fillStyle; }
  #|          else attrs[name] = value;
  #|        }
  #|      }
  #|      if (word && tag === 'span' && attrs['background-color'] === '#ffff00') attrs['background-color'] = '#ffe928';
  #|      return { tag, text: '', attrs,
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
  let nodes = if own_fragment {
    nodes.map(restore_nested_table)
  } else {
    normalize_office_lists(nodes)
  }
  let mut serial = 0
  fn id() -> String {
    let key = "html:\{serial}"
    serial += 1
    key
  }
  fn attr(node : ClipboardNode, key : String) -> String {
    node.attrs.get(key).unwrap_or("")
  }
  fn dimension(raw : String) -> Int32 {
    if raw.is_empty() || raw.length() > 5 {
      return 0
    }
    let mut value = 0
    for ch in raw {
      if ch < '0' || ch > '9' {
        return 0
      }
      value = value * 10 + ch.to_int() - '0'.to_int()
    }
    value
  }
  fn ignored(tag : String) -> Bool {
    [
      "script", "style", "template", "head", "meta", "link", "iframe", "object",
      "embed", "svg", "math", "input", "button", "select", "textarea", "title",
    ].contains(tag)
  }
  fn foreign_image(node : ClipboardNode) -> Bool {
    node.tag == "img" &&
    (
      (feishu && attr(node, "data-lark-image") == "true") ||
      attr(node, "office-image") == "true"
    )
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
    (!attr(node, "src").is_empty() || foreign_image(node))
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
    let weight = attr(node, "font-weight")
    if ["normal", "400"].contains(weight) {
      result.retain(mark => mark != Bold)
    } else if ["b", "strong"].contains(node.tag) ||
      ["bold", "bolder", "600", "700", "800", "900"].contains(weight) {
      result.push(Bold)
    }
    let slant = attr(node, "font-style")
    if slant == "normal" {
      result.retain(mark => mark != Italic)
    } else if ["i", "em"].contains(node.tag) ||
      ["italic", "oblique"].contains(slant) {
      result.push(Italic)
    }
    if node.tag == "code" {
      result.push(Code)
    }
    let math = attr(node, "data-ourdocs-math")
    if node.tag == "span" && !math.is_empty() && math.length() <= 128 {
      result.push(Math(math))
    }
    if node.tag == "u" ||
      attr(node, "text-decoration").contains("underline") ||
      attr(node, "text-decoration-line").contains("underline") {
      result.push(Underline)
    }
    if ["s", "del", "strike"].contains(node.tag) ||
      attr(node, "text-decoration").contains("line-through") ||
      attr(node, "text-decoration-line").contains("line-through") {
      result.push(Strikethrough)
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
    !attr(node, "data-ourdocs-math").is_empty() ||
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
          if foreign_image(node) {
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
      let mut after_image = false
      let first_nested = child.children.search_by(node => {
        node.tag == "ol" || node.tag == "ul"
      })
      let ordered_content = first_nested is Some(index) &&
        child.children[index + 1:]
        .iter()
        .any(node => node.tag == "#office-content")
      fn flush() {
        if !emitted || !runs.is_empty() {
          let value = if !own_fragment &&
            runs.length() == 1 &&
            runs[0].text == "\u2028" {
            []
          } else {
            runs.copy()
          }
          let target = if emitted && after_image && !after_children {
            owned
          } else {
            out
          }
          target.push(
            Text(
              if emitted {
                id()
              } else {
                owner
              },
              if after_children || after_image {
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
          } else if node.tag == "#office-content" ||
            (
              own_fragment &&
              node.tag == "div" &&
              attr(node, "data-ourdocs-list-content") == "true"
            ) {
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
            if ordered_content {
              owned.append(flow([node], pre, Paragraph, marked))
              continue
            }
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
          } else if contains_image(node) {
            flush()
            owned.append(flow([node], preserve(node, pre), Paragraph, marked))
            after_image = true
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
              let count = dimension(attr(child, "span")).clamp(min=1, max=32)
              for _ in 0..<count.min(32 - column_nodes.length()) {
                column_nodes.push(child)
              }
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
                occupied.insert(ri.to_string() + ":" + ci.to_string())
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
          let table_width = dimension(attr(node, "width"))
          fn column_width(node : ClipboardNode) -> Int32 {
            let width = dimension(attr(node, "width"))
            let percent = dimension(attr(node, "width-percent"))
            if width == 0 && percent <= 10000 {
              (table_width * percent + 5000) / 10000
            } else {
              width
            }
          }
          let cell_widths = Array::make(count, 0)
          for (_, c, _, cs, cell) in positions {
            if cs == 1 && cell_widths[c] == 0 {
              cell_widths[c] = column_width(cell)
            }
          }
          let columns = Array::makei(count, index => {
            let column = column_nodes.get(index)
            let explicit = column
              .map(column => {
                dimension(attr(column, "data-ourdocs-column-width"))
              })
              .unwrap_or(0)
            let style_width = column.map(column_width).unwrap_or(0)
            let width = if explicit > 0 {
              explicit
            } else if style_width > 0 {
              style_width
            } else if feishu && feishu_widths.get(index) is Some(raw) {
              dimension(raw)
            } else {
              cell_widths[index]
            }
            @core.TableColumn::{
              id: id(),
              width: if width > 0 {
                width.clamp(min=80, max=1600)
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
            let horizontal_hint = node.attrs
              .get("text-align")
              .unwrap_or_else(() => {
                let align = attr(node, "align")
                if !align.is_empty() {
                  align
                } else {
                  let content = node.children.filter(child => {
                    child.tag != "#text" || !child.text.trim().is_empty()
                  })
                  if content is [paragraph] && paragraph.tag == "p" {
                    paragraph.attrs
                    .get("text-align")
                    .unwrap_or(attr(paragraph, "align"))
                  } else {
                    ""
                  }
                }
              })
            let vertical_hint = node.attrs
              .get("vertical-align")
              .unwrap_or(attr(node, "valign"))
            let horizontal : @core.CellAlignment = match
              horizontal_hint.to_lower() {
              "center" => Center
              "right" | "end" => Right
              _ => Left
            }
            let vertical : @core.CellVerticalAlignment = match
              vertical_hint.to_lower() {
              "middle" | "center" => Middle
              "bottom" => Bottom
              _ => Top
            }
            if horizontal != Left || vertical != Top {
              cell_styles[cell] = { horizontal, vertical, }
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
  BlockBoundary(@core.BlockDestination)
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
  guard html.contains("<img") ||
    html.contains("<IMG") ||
    html.contains("<v:imagedata") else {
    return clipboard_file_fragment(files)
  }
  let sources : Array[(String, String)] = []
  guard html_fragment(html, image_sources=sources) is Some(fragment) &&
    !sources.is_empty() else {
    return clipboard_file_fragment(files)
  }
  let matched_files = files.length() == sources.length()
  let unresolved = sources.filter(source => source.1.is_empty()).length()
  let matched_placeholders = files.length() == unresolved
  let mut placeholder = 0
  let inputs : Array[(String, ClipboardImageSource)] = []
  for index, source in sources {
    let (slot, url) = source
    let inline = clipboard_data_image(url)
    if inline.get(0) is Some(file) {
      inputs.push((slot, ClipboardFile(file)))
    } else if matched_files {
      inputs.push((slot, ClipboardFile(files[index])))
    } else if url.is_empty() && matched_placeholders {
      inputs.push((slot, ClipboardFile(files[placeholder])))
      placeholder += 1
    } else if url.has_prefix("https://") {
      inputs.push((slot, RemoteImage(url)))
    }
  }
  Some((fragment, inputs))
}

///|
fn clipboard_file_fragment(
  files : Array[ImageFile],
) -> (@core.Fragment, Array[(String, ClipboardImageSource)])? {
  guard !files.is_empty() else { return None }
  let blocks = []
  let sources = []
  // The caller rejects a paste beyond the sixteen-image limit.
  for index, file in files[:files.length().min(17)] {
    let slot = "clipboard-image-" + index.to_string()
    blocks.push(
      @core.Block::Text(
        slot,
        Image(@core.ImageAttributes::new(slot, clipboard_file_name(file))),
        [],
      ),
    )
    sources.push((slot, ClipboardFile(file)))
  }
  Some(({ version: 1, blocks, open_start: false, open_end: false, }, sources))
}

///|
extern "js" fn clipboard_file_name(file : ImageFile) -> String =
  #|file => (file.name || '').slice(0, 255).replaceAll('\u0000', '')

///|
extern "js" fn clipboard_data_image(source : String) -> FixedArray[ImageFile] =
  #|source => {
  #|  const format = /^data:image\/(png|jpeg|webp);base64,/i.exec(source);
  #|  if (!format) return [];
  #|  try {
  #|    const decoded = atob(source.slice(format[0].length));
  #|    if (!decoded.length || decoded.length > 10485760) return [];
  #|    const bytes = new Uint8Array(decoded.length);
  #|    for (let i = 0; i < decoded.length; i++) bytes[i] = decoded.charCodeAt(i);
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
  let attachments : Map[String, @core.AttachmentAttributes] = Map([])
  for leaf in document.leaves() {
    if leaf.kind is Image(attrs) {
      allowed.insert(attrs.attachment_id)
    } else if leaf.kind is Attachment(attrs) {
      attachments[attrs.attachment_id] = attrs
    }
  }
  fn safe_images(blocks : Array[@core.Block]) -> Array[@core.Block] {
    blocks.map(block => {
      match block {
        Quote(id, children) => Quote(id, safe_images(children))
        Table(id, data) => Table(id, data.map_cells(id, safe_images))
        Text(id, Image(attrs), _) if !allowed.contains(attrs.attachment_id) =>
          @core.Block::paragraph(id, attrs.alt)
        Text(id, Attachment(attrs), _) if attachments.get(attrs.attachment_id) !=
          Some(attrs) => @core.Block::paragraph(id, attrs.filename)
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
    options: None,
  }
  .to_json()
  .stringify()
}

///|
fn clipboard_request(
  session : @collab.Session,
  raw : String,
  clipboard_image~ : (String) -> ClipboardImageRequest? = _ => None,
  text_limit~ : Int32? = None,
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
  let before = view.snapshot
  if text_limit is Some(limit) {
    let start = before.document.offset_of(before.selection.anchor)
    let end = before.document.offset_of(before.selection.focus)
    let room = limit -
      before.document.plain_text().length() +
      (end - start).abs()
    let text = request.text
      .replace_all(old="\r\n", new="\n")
      .replace_all(old="\r", new="\n")
    let boundary = room.min(text.length()).max(0)
    let boundary = if boundary > 0 &&
      boundary < text.length() &&
      text.unsafe_get(boundary) >= 0xdc00 &&
      text.unsafe_get(boundary) <= 0xdfff {
      boundary - 1
    } else {
      boundary
    }
    if boundary == 0 {
      return empty.to_json().stringify()
    }
    session.dispatch(PastePlainText(text[:boundary].to_owned()))
    return { ..empty, accepted: true, }.to_json().stringify()
  }
  let fragment = decode_clipboard_fragment(
    request.internal,
    request.html,
    plain=request.plain,
  ).map(fragment => safe_clipboard_fragment(fragment, before.document))
  let text = if request.text.length() <= @core.clipboard_limit {
    request.text
  } else {
    ""
  }
  // Commit the default interpretation before looking for alternate formats.
  if fragment is Some(fragment) {
    session.dispatch(PasteFragment(fragment))
  } else if !text.is_empty() {
    session.dispatch(PasteText(text))
  } else {
    return empty.to_json().stringify()
  }
  let accepted = { ..empty, accepted: true, }
  let after = session.view().snapshot
  guard !request.plain &&
    before.document != after.document &&
    before.supports_inline_formatting() else {
    return accepted.to_json().stringify()
  }
  let rich = fragment.map(clipboard_has_rich_interpretation).unwrap_or(false)
  let plain_text = if text.is_empty() && rich {
    fragment.unwrap().plain_text()
  } else {
    text
  }
  let plain = rich &&
    !plain_text.is_empty() &&
    plain_text.length() <= @core.clipboard_limit
  let markdown = markdown_clipboard_fragment(text).filter(candidate => {
    fragment.map(default => default.html() != candidate.html()).unwrap_or(true)
  })
  guard plain || markdown is Some(_) else {
    return accepted.to_json().stringify()
  }
  let bounds = (
    before.document.offset_of(before.selection.anchor),
    before.document.offset_of(before.selection.focus),
  )
  let token = session.prepare_paste_choice(
    bounds,
    plain?=if plain { Some(plain_text) } else { None },
    markdown?,
  )
  {
    ..accepted,
    options: Some({
      token,
      offset: after.document.offset_of(after.selection.focus),
      plain,
      markdown: markdown is Some(_),
    }),
  }
  .to_json()
  .stringify()
}

///|
fn clipboard_has_rich_interpretation(fragment : @core.Fragment) -> Bool {
  fragment.blocks.any(block => {
    match block {
      Text(_, kind, runs) =>
        kind != Paragraph || runs.any(run => !run.marks.is_empty())
      Quote(_, _) | Table(_, _) => true
    }
  })
}

///|
extend ClipboardReply with ToJson::{to_json}

///|
extend ClipboardRequest with ToJson::{to_json}
