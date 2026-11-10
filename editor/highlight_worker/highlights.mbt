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
fn capture_kind(name : String) -> Int32 {
  if name.contains("comment") {
    1
  } else if name.contains("string") ||
    name.contains("character") ||
    name.contains("escape") {
    2
  } else if name.contains("keyword") || name.contains("boolean") {
    3
  } else if name.contains("number") || name.contains("constant") {
    4
  } else if name.contains("type") || name.contains("constructor") {
    5
  } else if name.contains("function") || name.contains("method") {
    6
  } else if name.contains("punctuation") || name.contains("operator") {
    7
  } else {
    0
  }
}

///|
/// Resolve nested captures with a sweep and a priority heap: O(n log n).
/// Comments win over tokens; tokens win over broad string/interpolation spans.
fn color_ranges(
  captures : Array[Capture],
  from : Int32,
  to : Int32,
) -> Array[ColorRange] {
  let events : Array[(Int32, Int32, Bool)] = []
  let kinds = []
  for i, capture in captures {
    let kind = capture_kind(capture.name)
    kinds.push(kind)
    let start = capture.start.max(from)
    let end = capture.end.min(to)
    if kind != 0 && start < end {
      events.push((start, i, true))
      events.push((end, i, false))
    }
  }
  events.sort_by((a, b) => a.0.compare(b.0))
  let live = Array::make(captures.length(), false)
  let queue : @priority_queue.PriorityQueue[(Int32, Int32)] = @priority_queue.PriorityQueue([],
  )
  let ranges : Array[ColorRange] = []
  let mut i = 0
  while i < events.length() {
    let start = events[i].0
    while i < events.length() && events[i].0 == start {
      let (_, index, opening) = events[i]
      live[index] = opening
      if opening {
        let priority = match kinds[index] {
          1 => 100
          2 => 20
          _ => 40
        }
        queue.push((priority, index))
      }
      i += 1
    }
    while queue.peek() is Some((_, index)) && !live[index] {
      queue.pop() |> ignore
    }
    if i < events.length() && queue.peek() is Some((_, index)) {
      let end = events[i].0
      let kind = kinds[index]
      if ranges.last() is Some(last) && last.end == start && last.kind == kind {
        ranges[ranges.length() - 1] = { ..last, end, }
      } else {
        ranges.push({ start, end, kind, })
      }
    }
  }
  ranges
}
