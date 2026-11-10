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
#derive(ToJson)
struct Position {
  row : Int32
  column : Int32
}

///|
#derive(ToJson)
struct Edit {
  startIndex : Int32
  oldEndIndex : Int32
  newEndIndex : Int32
  startPosition : Position
  oldEndPosition : Position
  newEndPosition : Position
}

///|
struct BlockState {
  language : String
  mut source : String
  mut revision : Int32
  mut parser : Parser?
  edits : Array[Edit]
  mut from : Int32
  mut to : Int32
  mut loading : Bool
  mut request : Int32
}

///|
let blocks : Map[String, BlockState] = Map([])

///|
fn position(text : String, offset : Int32) -> Position {
  let mut row = 0
  let mut column = 0
  for i in 0..<offset {
    if text.unsafe_get(i) == 10 {
      row += 1
      column = 0
    } else {
      column += 1
    }
  }
  { row, column, }
}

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
fn process(key : String, state : BlockState) -> Unit {
  guard blocks.get(key) is Some(current) && physical_equal(current, state) else {
    return
  }
  if state.parser is Some(parser) {
    let revision = state.revision
    safe_parse(
      parser,
      state.source,
      edits_json(state.edits),
      state.from,
      state.to,
      (raw, error) => {
        state.edits.clear()
        if !error.is_empty() {
          destroy(parser)
          state.parser = None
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
            color_ranges(captures, state.from, state.to),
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
    create_parser(state.language, (parser, error) => {
      if blocks.get(key) is Some(current) && physical_equal(current, state) {
        state.loading = false
        if !error.is_empty() {
          fail(key, state.revision, error, request=state.request)
        } else {
          state.parser = Some(parser)
          // Initial parse reads the latest committed source, not its pending edits.
          state.edits.clear()
          process(key, state)
        }
      } else if error.is_empty() {
        destroy(parser)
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
    if blocks.get(request.key) is Some(state) {
      if state.parser is Some(parser) {
        destroy(parser)
      }
    }
    blocks.remove(request.key) |> ignore
    return
  }
  if request.kind == "open" {
    if !["moonbit", "javascript", "typescript", "json", "python", "bash"].contains(
        request.language,
      ) {
      fail(
        request.key,
        request.revision,
        "Unsupported syntax language",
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
    if blocks.get(request.key) is Some(old) {
      if old.parser is Some(parser) {
        destroy(parser)
      }
    }
    let state : BlockState = {
      language: request.language,
      source: request.source,
      revision: request.revision,
      parser: None,
      edits: [],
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
    let edits = []
    for change in request.changes {
      if change.start < 0 ||
        change.end < change.start ||
        change.end > source.length() ||
        splits_surrogate(source, change.start) ||
        splits_surrogate(source, change.end) {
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
      edits.push({
        startIndex: change.start,
        oldEndIndex: change.end,
        newEndIndex: change.start + change.text.length(),
        startPosition: position(source, change.start),
        oldEndPosition: position(source, change.end),
        newEndPosition: position(next, change.start + change.text.length()),
      })
      source = next
    }
    state.source = source
    state.edits.append(edits)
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
  state.request = request.request
  state.from = request.from.max(0).min(state.source.length())
  state.to = request.to.max(state.from).min(state.source.length())
  process(request.key, state)
}

///|
fn main {
  expose(parse)
  listen(receive)
}

///|
fn edits_json(edits : Array[Edit]) -> String {
  let value : Json = @json.to_json(edits)
  value.stringify()
}
