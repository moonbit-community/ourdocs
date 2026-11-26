///|
#derive(FromJson, ToJson)
struct Change {
  start : Int32
  end : Int32
  text : String
}

///|
#derive(FromJson)
struct Request {
  kind : String
  key : String
  language : String
  revision : Int32
  base : Int32
  source : String
  from : Int32
  to : Int32
  changes : Array[Change]
  request : Int32
}

///|
struct BlockState {
  language : String
  mut source : String
  mut revision : Int32
  mut tokenizer : Tokenizer?
  mut brackets : BracketIndex?
  mut bracket_scan_failed : Bool
  mut from : Int32
  mut to : Int32
  mut loading : Bool
  mut request : Int32
}

///|
let blocks : Map[String, BlockState] = Map([])

///|
// The latest queried block owns the index, bounded by the source size limit.
let indexed_block : Ref[String?] = { val: None, }

///|
fn splits_surrogate(text : String, offset : Int32) -> Bool {
  offset > 0 &&
  offset < text.length() &&
  text.unsafe_get(offset - 1) >= 0xD800 &&
  text.unsafe_get(offset - 1) <= 0xDBFF &&
  text.unsafe_get(offset) >= 0xDC00 &&
  text.unsafe_get(offset) <= 0xDFFF
}

///|
fn fail(
  key : String,
  revision : Int32,
  reason : String,
  request~ : Int32 = 0,
) -> Unit {
  let value : Json = {
    "key": key,
    "revision": revision,
    "error": reason,
    "request": request,
  }
  reply(value.stringify())
}

///|
fn match_brackets(key : String, state : BlockState, request : Request) -> Unit {
  let caret = request.from
  guard caret >= 0 && caret <= state.source.length() else {
    fail(
      key,
      state.revision,
      "Invalid bracket position",
      request=request.request,
    )
    return
  }
  if indexed_block.val != Some(key) {
    if indexed_block.val is Some(previous) && blocks.get(previous) is Some(old) {
      old.brackets = None
      old.bracket_scan_failed = false
    }
    indexed_block.val = Some(key)
  }
  if state.brackets is None && !state.bracket_scan_failed {
    let index = BracketIndex::new(state.source.length())
    let stack : Array[Int32] = []
    if state.language == "text" {
      index.scan(stack, state.source, 0, state.source.length())
      state.brackets = Some(index)
    } else if state.tokenizer is Some(tokenizer) {
      if scan_bracket_tokens(tokenizer, state.source.length(), (start, end) => {
          index.scan(stack, state.source, start, end)
        }) {
        state.brackets = Some(index)
      } else {
        state.bracket_scan_failed = true
      }
    }
  }
  let mut offset = caret
  let mut partner = -1
  if state.brackets is Some(index) {
    partner = index.match_at(offset)
    if partner < 0 {
      offset -= 1
      partner = index.match_at(offset)
    }
  }
  let value : Json = {
    "key": key,
    "revision": state.revision,
    "request": request.request,
    "offset": offset,
    "partner": partner,
  }
  reply(value.stringify())
}

///|
fn process(key : String, state : BlockState, edit? : Change) -> Unit {
  guard blocks.get(key) is Some(current) && physical_equal(current, state) else {
    return
  }
  if state.language == "text" {
    let value : Json = {
      "key": key,
      "revision": state.revision,
      "request": state.request,
      "ranges": [],
    }
    reply(value.stringify())
  } else if state.tokenizer is Some(tokenizer) {
    let revision = state.revision
    let change = match edit {
      Some(edit) => @json.to_json(edit)
      None => Json::null()
    }
    tokenize(
      tokenizer,
      state.source,
      change.stringify(),
      state.from,
      state.to,
      (raw, error) => {
        if !error.is_empty() {
          dispose_tokenizer(tokenizer)
          state.tokenizer = None
          fail(key, revision, error, request=state.request)
        } else {
          let result = match (try! @json.parse(raw)) {
            Object(fields) => fields
            _ => Map([])
          }
          let captures : Array[Capture] = @json.from_json(
            result.get("captures").unwrap_or(Json::array([])),
          ) catch {
            _ => []
          }
          result.remove("captures") |> ignore
          result["ranges"] = @json.to_json(
            color_token_ranges(captures, state.from, state.to),
          )
          result["key"] = Json::string(key)
          result["revision"] = Json::number(revision.to_double())
          result["request"] = Json::number(state.request.to_double())
          reply(Json::object(result).stringify())
        }
      },
    )
  } else if !state.loading {
    state.loading = true
    prepare_tokenizer(state.language, (tokenizer, error) => {
      if blocks.get(key) is Some(current) && physical_equal(current, state) {
        state.loading = false
        if !error.is_empty() {
          fail(key, state.revision, error, request=state.request)
        } else {
          state.tokenizer = Some(tokenizer)
          // The first tokenization reads the latest committed source.
          process(key, state)
        }
      } else if error.is_empty() {
        dispose_tokenizer(tokenizer)
      }
    })
  }
}

///|
fn receive(raw : String) -> Unit {
  let request : Request = @json.from_json(@json.parse(raw)) catch {
    _ => return
  }
  if request.kind == "close" {
    if blocks.get(request.key) is Some(state) &&
      state.tokenizer is Some(tokenizer) {
      dispose_tokenizer(tokenizer)
    }
    blocks.remove(request.key) |> ignore
    return
  }
  if request.kind == "open" {
    if !@core.is_code_language(request.language) {
      fail(
        request.key,
        request.revision,
        "Unsupported syntax language",
        request=request.request,
      )
      return
    }
    if request.source.contains("\r") {
      fail(
        request.key,
        request.revision,
        "Invalid code line ending",
        request=request.request,
      )
      return
    }
    if request.source.length() > 2097152 ||
      (blocks.length() >= 32 && !blocks.contains(request.key)) {
      fail(
        request.key,
        request.revision,
        "Syntax worker capacity exceeded",
        request=request.request,
      )
      return
    }
    if blocks.get(request.key) is Some(old) && old.tokenizer is Some(tokenizer) {
      dispose_tokenizer(tokenizer)
    }
    let state : BlockState = {
      language: request.language,
      source: request.source,
      revision: request.revision,
      tokenizer: None,
      brackets: None,
      bracket_scan_failed: false,
      from: request.from.max(0).min(request.source.length()),
      to: request.to.max(request.from.max(0)).min(request.source.length()),
      loading: false,
      request: request.request,
    }
    blocks[request.key] = state
    process(request.key, state)
    return
  }
  guard blocks.get(request.key) is Some(state) else {
    fail(
      request.key,
      request.revision,
      "Missing syntax document",
      request=request.request,
    )
    return
  }
  let mut edit = None
  if request.kind == "edit" {
    if request.base != state.revision || request.revision <= request.base {
      fail(
        request.key,
        request.revision,
        "Syntax revision mismatch",
        request=request.request,
      )
      return
    }
    // Validate the whole sequential batch before changing the retained source.
    let mut source = state.source
    let mut prefix = source.length()
    let mut suffix = source.length()
    for change in request.changes {
      if change.start < 0 ||
        change.end < change.start ||
        change.end > source.length() ||
        splits_surrogate(source, change.start) ||
        splits_surrogate(source, change.end) ||
        change.text.contains("\r") {
        fail(
          request.key,
          request.revision,
          "Invalid syntax edit",
          request=request.request,
        )
        return
      }
      let next = source[:change.start].to_owned() +
        change.text +
        source[change.end:].to_owned()
      if next.length() > 2097152 {
        fail(
          request.key,
          request.revision,
          "Syntax size budget exceeded",
          request=request.request,
        )
        return
      }
      prefix = prefix.min(change.start)
      suffix = suffix.min(source.length() - change.end)
      source = next
    }
    if !request.changes.is_empty() {
      // Pierre reads ranges from the original revision. Coalesce our
      // sequential edits around the unchanged prefix and suffix.
      edit = Some({
        start: prefix,
        end: state.source.length() - suffix,
        text: source[prefix:source.length() - suffix].to_owned(),
      })
    }
    if source != state.source {
      state.brackets = None
      state.bracket_scan_failed = false
    }
    state.source = source
    state.revision = request.revision
  }
  if request.revision != state.revision {
    fail(
      request.key,
      request.revision,
      "Syntax revision mismatch",
      request=request.request,
    )
    return
  }
  if request.kind == "bracket" {
    match_brackets(request.key, state, request)
    return
  }
  state.request = request.request
  state.from = request.from.max(0).min(state.source.length())
  state.to = request.to.max(state.from).min(state.source.length())
  process(request.key, state, edit?)
}

///|
extern "js" fn listen(callback : (String) -> Unit) -> Unit =
  #|callback => { self.onmessage = e => callback(JSON.stringify(e.data)); }

///|
extern "js" fn reply(raw : String) -> Unit =
  #|raw => self.postMessage(JSON.parse(raw))

///|
fn main {
  listen(receive)
}
