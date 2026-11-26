///|
let legacy_code_languages : Set[String] = Set([
  "text", "moonbit", "javascript", "typescript", "json", "python", "bash", "rust",
  "go", "java", "c", "cpp", "csharp", "ruby", "php", "ocaml", "wat", "make", "asm",
  "commonlisp", "scheme",
])

///|
pub fn is_code_language(language : String) -> Bool {
  code_language_labels.contains(language)
}

///|
pub fn is_legacy_code_language(language : String) -> Bool {
  legacy_code_languages.contains(language)
}

///|
pub fn code_language_label(language : String) -> String {
  code_language_labels.get(language).unwrap_or(language)
}

///|
/// Normalize language labels from Markdown fences and HTML clipboard input.
pub fn normalize_code_language(label : String) -> String? {
  let label = label.trim().to_owned().to_lower()
  let language = if label.is_empty() {
    "text"
  } else {
    code_language_aliases.get(label).unwrap_or(label)
  }
  if is_code_language(language) {
    Some(language)
  } else {
    None
  }
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct CodeHeight {
  limited : Bool
  pixels : Int32?
}

///|
#derive(Eq, Debug, ToJson)
pub(all) struct CodeDisplay {
  word_wrap : Bool
  line_numbers : Bool
  bracket_matching : Bool
}

///|
pub fn CodeDisplay::default() -> CodeDisplay {
  { word_wrap: false, line_numbers: true, bracket_matching: true, }
}

///|
pub impl @json.FromJson for CodeDisplay with fn from_json(json, path) {
  guard json is Object(fields) else {
    raise path.error("Expected an object for code display options")
  }
  {
    word_wrap: @json.from_json(
      fields.get("word_wrap").unwrap_or(Json::null()),
      path=path.add_key("word_wrap"),
    ),
    line_numbers: @json.from_json(
      fields.get("line_numbers").unwrap_or(Json::null()),
      path=path.add_key("line_numbers"),
    ),
    bracket_matching: @json.from_json(
      fields.get("bracket_matching").unwrap_or(Json::boolean(true)),
      path=path.add_key("bracket_matching"),
    ),
  }
}

///|
let default_code_height : CodeHeight = { limited: false, pixels: None, }

///|
pub fn TextKind::is_code(self : TextKind) -> Bool {
  self.code_language() is Some(_)
}

///|
pub fn TextKind::code_language(self : TextKind) -> String? {
  match self {
    CodeBlock(language)
    | NamedCodeBlock(language, _)
    | CodeBlockWithHeight(language, _, _)
    | CodeBlockWithDisplay(language, _, _, _) => Some(language)
    _ => None
  }
}

///|
pub fn TextKind::code_filename(self : TextKind) -> String {
  match self {
    NamedCodeBlock(_, filename)
    | CodeBlockWithHeight(_, filename, _)
    | CodeBlockWithDisplay(_, filename, _, _) => filename
    _ => ""
  }
}

///|
pub fn TextKind::code_height(self : TextKind) -> CodeHeight {
  match self {
    CodeBlockWithHeight(_, _, height) | CodeBlockWithDisplay(_, _, height, _) =>
      height
    _ => default_code_height
  }
}

///|
pub fn TextKind::code_display(self : TextKind) -> CodeDisplay {
  if self is CodeBlockWithDisplay(_, _, _, display) {
    display
  } else {
    CodeDisplay::default()
  }
}

///|
fn CodeHeight::valid(self : CodeHeight) -> Bool {
  self.pixels.unwrap_or(1) > 0
}

///|
pub fn code_kind(
  language : String,
  filename : String,
  height~ : CodeHeight = default_code_height,
  display~ : CodeDisplay = CodeDisplay::default(),
) -> TextKind {
  if display != CodeDisplay::default() {
    CodeBlockWithDisplay(language, filename, height, display)
  } else if height != default_code_height {
    CodeBlockWithHeight(language, filename, height)
  } else if filename.is_empty() {
    CodeBlock(language)
  } else {
    NamedCodeBlock(language, filename)
  }
}

///|
fn valid_code_filename(filename : String) -> Bool {
  filename.length() <= 255 &&
  filename
  .iter()
  .all(char => {
    char >= ' ' &&
    !(char >= '\u007f' && char <= '\u009f') &&
    char != '\u2028' &&
    char != '\u2029'
  })
}

///|
fn rename_code_block(state : State, id : String, filename : String) -> State {
  guard !state.composing &&
    valid_code_filename(filename) &&
    state.current.document.block(id) is Some(Text(_, kind, _)) &&
    kind.code_language() is Some(language) &&
    filename != kind.code_filename() else {
    return state
  }
  let document : Document = {
    blocks: set_kind(
      state.current.document.blocks,
      Set::from_array([id]),
      code_kind(
        language,
        filename,
        height=kind.code_height(),
        display=kind.code_display(),
      ),
      preserve_code_metadata=false,
    ),
  }
  record(state, { ..state.current, document, }, state.next_id, [
    SetCodeFilename(id, filename),
  ])
}

///|
fn update_code_settings(state : State, id : String, command : Command) -> State {
  guard !state.composing &&
    state.current.document.block(id) is Some(Text(_, kind, _)) &&
    kind.code_language() is Some(language) else {
    return state
  }
  let height = kind.code_height()
  let display = kind.code_display()
  let (height, display, operation) = match command {
    ToggleCodeHeightLimit(_) => {
      let limited = !height.limited
      ({ ..height, limited, }, display, SetCodeHeightLimit(id, limited))
    }
    ResizeCodeBlock(_, pixels) if height.limited && pixels != height.pixels => {
      let height = { ..height, pixels, }
      guard height.valid() else { return state }
      (height, display, SetCodeHeight(id, pixels))
    }
    ToggleCodeWordWrap(_) => {
      let word_wrap = !display.word_wrap
      (height, { ..display, word_wrap, }, SetCodeWordWrap(id, word_wrap))
    }
    ToggleCodeLineNumbers(_) => {
      let line_numbers = !display.line_numbers
      (
        height,
        { ..display, line_numbers, },
        SetCodeLineNumbers(id, line_numbers),
      )
    }
    ToggleCodeBracketMatching(_) => {
      let bracket_matching = !display.bracket_matching
      (
        height,
        { ..display, bracket_matching, },
        SetCodeBracketMatching(id, bracket_matching),
      )
    }
    _ => return state
  }
  let document : Document = {
    blocks: set_kind(
      state.current.document.blocks,
      Set::from_array([id]),
      code_kind(language, kind.code_filename(), height~, display~),
      preserve_code_metadata=false,
    ),
  }
  record(state, { ..state.current, document, }, state.next_id, [operation])
}

///|
fn indent_code(state : State, outdent : Bool) -> State {
  if state.composing {
    return state
  }
  let snapshot = state.current
  let point = snapshot.selection.focus
  guard point.block == snapshot.selection.anchor.block else { return state }
  let leaf = snapshot.document
    .leaves()
    .iter()
    .find_first(leaf => leaf.id == point.block)
    .unwrap()
  guard leaf.kind.is_code() else { return state }
  let a = snapshot.selection.anchor.offset
  let b = point.offset
  let left = a.min(b)
  let right = a.max(b)
  if left == right && !outdent {
    return replace_text(state, leaf.start + left, leaf.start + right, "  ")
  }
  let starts = [0]
  for i in 0..<leaf.text.length() {
    if leaf.text.unsafe_get(i) == 10 {
      starts.push(i + 1)
    }
  }
  let changed = starts.filter(at => {
    at <= right &&
    (at == 0 || at < right || left == right) &&
    (at >= left || (at <= left && !leaf.text[at:left].contains("\n")))
  })
  let mut next = state
  let operations = []
  let mut anchor = a
  let mut focus = b
  for at in changed.rev_iter() {
    let remove = if outdent {
      if leaf.text[at:].has_prefix("\t") {
        1
      } else if leaf.text[at:].has_prefix("  ") {
        2
      } else if leaf.text[at:].has_prefix(" ") {
        1
      } else {
        0
      }
    } else {
      0
    }
    let insert = if outdent { "" } else { "  " }
    if remove == 0 && insert.is_empty() {
      continue
    }
    next = replace_text(next, leaf.start + at, leaf.start + at + remove, insert)
    operations.append(next.operations)
    let delta = insert.length() - remove
    if a >= at {
      anchor += delta.max(-(a - at).min(remove))
    }
    if b >= at {
      focus += delta.max(-(b - at).min(remove))
    }
  }
  next = next.apply(Select(leaf.start + anchor, leaf.start + focus))
  { ..next, operations, }
}

///|
fn exit_code(state : State) -> State {
  if state.composing {
    return state
  }
  let point = state.current.selection.focus
  let leaf = state.current.document
    .leaves()
    .iter()
    .find_first(leaf => leaf.id == point.block)
    .unwrap()
  guard leaf.kind.is_code() else { return state }
  let at = leaf.start + leaf.text.length()
  replace_text(state, at, at, "\n", parts=["", ""])
}
