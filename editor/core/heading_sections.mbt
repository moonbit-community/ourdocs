///|
/// The section stops at the next heading of the same or a higher rank.
pub fn Block::ends_heading_section(self : Block, level : Int32) -> Bool {
  self is Text(_, Heading(next), _) && next <= level
}

///|
pub fn Document::heading_section(
  self : Document,
  heading : String,
) -> Array[Block] {
  fn find(blocks : Array[Block]) -> Array[Block]? {
    for i, block in blocks {
      match block {
        Text(id, Heading(level), _) if id == heading => {
          let mut end = i + 1
          while end < blocks.length() &&
                !blocks[end].ends_heading_section(level) {
            end += 1
          }
          return Some(blocks[i:end].to_owned())
        }
        Quote(_, children) =>
          if find(children) is Some(found) {
            return Some(found)
          }
        Table(id, data) =>
          for row in data.rows {
            for column in data.columns {
              if data.cell_visible(row, column.id) &&
                find(data.cell(id, row, column.id)) is Some(found) {
                return Some(found)
              }
            }
          }
        _ => ()
      }
    }
    None
  }
  find(self.blocks).unwrap_or([])
}
