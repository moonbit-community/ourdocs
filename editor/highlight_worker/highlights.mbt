///|
#derive(FromJson)
struct Capture {
  start : Int32
  end : Int32
  name : String
}

///|
#derive(Eq, Debug, ToJson)
struct ColorRange {
  start : Int32
  end : Int32
  kind : Int32
}

///|
fn token_kind(name : String) -> Int32 {
  let prefix = name.split(".").iter().next().unwrap_or("")
  match prefix {
    "comment" => 1
    "string" | "link_uri" => 2
    "keyword" | "preproc" | "tag" | "diff" => 3
    "constant" | "number" | "boolean" | "property" => 4
    "type" | "constructor" | "namespace" | "attribute" | "enum" => 5
    "function" | "label" | "selector" | "title" | "link_text" => 6
    "operator" | "punctuation" => 7
    _ => 0
  }
}

///|
fn color_token_ranges(
  captures : Array[Capture],
  from : Int32,
  to : Int32,
) -> Array[ColorRange] {
  let ranges : Array[ColorRange] = []
  for capture in captures {
    let kind = token_kind(capture.name)
    let start = capture.start.max(from)
    let end = capture.end.min(to)
    if kind != 0 && start < end {
      if ranges.last() is Some(last) && last.end == start && last.kind == kind {
        ranges[ranges.length() - 1] = { ..last, end, }
      } else {
        ranges.push({ start, end, kind, })
      }
    }
  }
  ranges
}
