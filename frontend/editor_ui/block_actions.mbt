///|
/// Structural menu hosts share the same command plan for a stable block target.
fn block_action_commands(
  snapshot : @core.Snapshot,
  block : String,
  action : String,
) -> Array[@core.Command]? {
  if snapshot.document.table(block) is Some(table) &&
    table_setting_commands(table, block, action) is Some(commands) {
    return Some(commands)
  }
  let image_command : @core.Command? = match action {
    "image-align-left" => Some(SetImageAlignment(block, Left))
    "image-align-center" => Some(SetImageAlignment(block, Center))
    "image-hidpi" => Some(ToggleImageHiDpi(block))
    _ => None
  }
  if image_command is Some(command) {
    guard snapshot.document.block(block) is Some(Text(_, Image(_), _)) else {
      return None
    }
    return Some([command])
  }
  if action == "move-up" || action == "move-down" {
    return Some(
      snapshot.document
      .block_move_target(block, action == "move-down")
      .map(target => {
        [
          @core.Command::MoveBlockTo(
            block,
            if action == "move-down" {
              After(target)
            } else {
              Before(target)
            },
          ),
        ]
      })
      .unwrap_or([]),
    )
  }
  if action == "delete" {
    return Some([DeleteBlock(block)])
  }
  if action == "duplicate" {
    return Some([DuplicateBlock(block)])
  }
  if action == "unwrap" {
    return Some([UnwrapContainer(block)])
  }
  if action == "table" ||
    action == "insert:table" ||
    action == "insert-before:table" {
    return Some([InsertTable(block, action != "insert-before:table")])
  }
  if action == "insert" ||
    action == "insert-before" ||
    action.has_prefix("insert:") ||
    action.has_prefix("insert-before:") {
    let after = action == "insert" || action.has_prefix("insert:")
    let choice = if action.has_prefix("insert-before:") {
      action[14:].to_owned()
    } else if action.has_prefix("insert:") {
      action[7:].to_owned()
    } else {
      "paragraph"
    }
    guard insertion_kind(choice) is Some(kind) else { return None }
    return Some([
      InsertBlock({ reference: block, kind, after, quoted: choice == "quote", }),
    ])
  }
  None
}

///|
fn table_setting_commands(
  table : @core.TableData,
  block : String,
  action : String,
) -> Array[@core.Command]? {
  if action == "table-reset-row-heights" {
    return Some(
      table.rows.map(row => TableAction(block, SetRowHeight(row, None))),
    )
  }
  let edit : @core.TableEdit = match action {
    "table-header-row" => SetHeaderRow(!table.header_row)
    "table-header-column" => SetHeaderColumn(!table.header_column)
    "table-align-left" => SetAlignment(Left)
    "table-align-center" => SetAlignment(Center)
    _ => return None
  }
  Some([TableAction(block, edit)])
}
