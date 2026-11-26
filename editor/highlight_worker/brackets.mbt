///|
// Pairs are encoded as offset + 1 so zero represents an unpaired position.
#external
type BracketIndex

///|
fn closing_bracket(unit : UInt16) -> UInt16 {
  match unit {
    41 => 40 // ()
    93 => 91 // []
    125 => 123 // {}
    _ => 0
  }
}

///|
extern "js" fn BracketIndex::new(length : Int32) -> BracketIndex =
  #|length => new Int32Array(length)

///|
extern "js" fn BracketIndex::pair(
  self : BracketIndex,
  open : Int32,
  close : Int32,
) -> Unit =
  #|(pairs, open, close) => {
  #|  pairs[open] = close + 1;
  #|  pairs[close] = open + 1;
  #|}

///|
extern "js" fn BracketIndex::match_at(
  self : BracketIndex,
  offset : Int32,
) -> Int32 =
  #|(pairs, offset) => (pairs[offset] ?? 0) - 1

///|
fn BracketIndex::scan(
  self : BracketIndex,
  stack : Array[Int32],
  source : String,
  start : Int32,
  end : Int32,
) -> Unit {
  for offset in start..<end {
    let unit = source.unsafe_get(offset)
    match unit {
      40 | 91 | 123 => stack.push(offset)
      41 | 93 | 125 =>
        if stack.last() is Some(open) {
          if source.unsafe_get(open) == closing_bracket(unit) {
            self.pair(open, offset)
            stack.pop() |> ignore
          } else {
            // Crossing delimiters break the current nesting.
            stack.clear()
          }
        }
      _ => ()
    }
  }
}
