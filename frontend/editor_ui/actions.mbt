///|
fn execute_action(
  editor : @browser.Editor,
  state : Chrome,
  action : String,
) -> (Chrome, @rabbita.Cmd) {
  let snapshot = (editor.read)()
  let close : Chrome = {
    ..state,
    surface: Closed,
    dismissed: "",
    invalid: false,
  }
  if is_composing(editor.id) {
    return (close, @rabbita.none)
  }
  if action == "apply-color" {
    let commands = if state.surface is ColorEditor(anchor, focus) {
      guard (editor.resolve)(anchor, focus) is Some((start, end)) else {
        return (close, editor.focus)
      }
      let selected = {
        ..snapshot,
        selection: {
          anchor: snapshot.document.point_at(start),
          focus: snapshot.document.point_at(end),
        },
      }
      editor.commands([Select(start, end), state.last_color.command(selected)])
    } else {
      editor.command(state.last_color.command(snapshot))
    }
    return ({ ..state, surface: Selection, dismissed: "", }, commands)
  }
  if action == "colors" {
    if state.surface is ColorEditor(_, _) {
      return ({ ..state, surface: Selection, }, editor.focus)
    }
    let start = snapshot.document.offset_of(snapshot.selection.anchor)
    let end = snapshot.document.offset_of(snapshot.selection.focus)
    let (left, right) = (editor.capture)(start, end)
    let (anchor, focus) = if start > end {
      (right, left)
    } else {
      (left, right)
    }
    return (
      { ..state, surface: ColorEditor(anchor, focus), },
      @cmd.custom_cmd(
        _ => {
          place_surface(editor.id)
          focus_colors(editor.id)
        },
        kind=@cmd.after_render,
      ),
    )
  }
  if action == "reset-colors" ||
    action.has_prefix("foreground:") ||
    action.has_prefix("background:") {
    guard state.surface is ColorEditor(anchor, focus) else {
      return (state, @rabbita.none)
    }
    guard (editor.resolve)(anchor, focus) is Some((start, end)) else {
      return (close, editor.focus)
    }
    if action == "reset-colors" {
      return (
        { ..state, surface: Selection, },
        editor.commands([
          Select(start, end),
          SetForeground(None),
          SetBackground(None),
        ]),
      )
    }
    let background = action.has_prefix("background:")
    let value = action[11:].to_owned()
    let choice = if background {
      @core.BackgroundColor::from_key(value).map(color => {
        ColorChoice::Highlight(color)
      })
    } else {
      @core.TextColor::from_key(value).map(color => ColorChoice::Text(color))
    }
    if value != "default" && choice is None {
      return (state, @rabbita.none)
    }
    return (
      {
        ..state,
        surface: Selection,
        last_color: choice.unwrap_or(state.last_color),
      },
      editor.commands([
        Select(start, end),
        match choice {
          Some(Highlight(color)) => SetBackground(Some(color))
          Some(Text(color)) => SetForeground(Some(color))
          None if background => SetBackground(None)
          None => SetForeground(None)
        },
      ]),
    )
  }
  if action == "link" {
    if !snapshot.supports_inline_formatting() {
      return (state, @rabbita.none)
    }
    let (start, end) = link_range(snapshot)
    let (anchor, focus) = (editor.capture)(start, end)
    let address = snapshot.marks
      .iter()
      .filter_map(mark => {
        match mark {
          Link(url) => Some(url)
          _ => None
        }
      })
      .next()
      .unwrap_or("")
    return (
      { ..state, surface: LinkEditor(anchor, focus), address, invalid: false, },
      @cmd.custom_cmd(
        _ => {
          place_surface(editor.id)
          focus_link(editor.id)
        },
        kind=@cmd.after_render,
      ),
    )
  }
  if action == "apply-link" || action == "remove-link" {
    guard state.surface is LinkEditor(anchor, focus) else {
      return (state, @rabbita.none)
    }
    if action == "apply-link" && !@core.safe_link(state.address) {
      return ({ ..state, invalid: true, }, @rabbita.none)
    }
    guard (editor.resolve)(anchor, focus) is Some((start, end)) else {
      return (close, editor.focus)
    }
    let commands : Array[@core.Command] = [Select(start, end), RemoveLink]
    if action == "apply-link" {
      commands.push(ToggleMark(Link(state.address)))
    }
    return (close, editor.commands(commands))
  }

  if action == "block" || action.has_prefix("block:") {
    let block = if action.has_prefix("block:") {
      action[6:].to_owned()
    } else {
      snapshot.selection.focus.block
    }
    if state.surface == BlockMenu(block) && !state.menu_pointer {
      return (close, editor.focus)
    }
    return (
      {
        ..state,
        surface: BlockMenu(block),
        menu: @menu.State::new(),
        menu_pointer: false,
      },
      @cmd.custom_cmd(_ => place_surface(editor.id), kind=@cmd.after_render),
    )
  }
  let block = match state.surface {
    Slash(id, _, _, _) | BlockMenu(id) => id
    _ =>
      if state.hovered.is_empty() {
        snapshot.selection.focus.block
      } else {
        state.hovered
      }
  }

  if snapshot.document.table(block) is Some(table) {
    let command : @core.Command? = match action {
      "table-header-row" =>
        Some(TableAction(block, SetHeaderRow(!table.header_row)))
      "table-header-column" =>
        Some(TableAction(block, SetHeaderColumn(!table.header_column)))
      "table-align-left" => Some(TableAction(block, SetAlignment(Left)))
      "table-align-center" => Some(TableAction(block, SetAlignment(Center)))
      _ => None
    }
    if command is Some(command) {
      return (
        if action == "table-header-row" || action == "table-header-column" {
          state
        } else {
          close
        },
        editor.command(command),
      )
    }
  }
  if action == "table" ||
    action == "insert:table" ||
    action == "insert-before:table" {
    let commands : Array[@core.Command] = []
    if state.surface is Slash(_, _, start, end) {
      commands.push(Replace(start, end, ""))
    }
    commands.push(InsertTable(block, action != "insert-before:table"))
    return (close, editor.commands(commands))
  }
  if action == "move-up" || action == "move-down" {
    guard snapshot.document.block_move_target(block, action == "move-down")
      is Some(target) else {
      return (close, editor.focus)
    }
    return (
      close,
      editor.commands([
        MoveBlockTo(
          block,
          if action == "move-down" {
            After(target)
          } else {
            Before(target)
          },
        ),
      ]),
    )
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
    if choice == "image" {
      return choose_image(
        editor,
        state,
        snapshot,
        if after {
          AfterBlock(block)
        } else {
          BeforeBlock(block)
        },
      )
    }
    guard insertion_kind(choice) is Some(kind) else {
      return (state, @rabbita.none)
    }
    return (
      close,
      editor.command(
        InsertBlock({
          reference: block,
          kind,
          after,
          quoted: choice == "quote",
        }),
      ),
    )
  }

  if action == "delete" {
    return (close, editor.command(DeleteBlock(block)))
  }
  if action == "duplicate" {
    return (close, editor.command(DuplicateBlock(block)))
  }
  if action == "table-reset-row-heights" {
    guard snapshot.document.table(block) is Some(table) else {
      return (close, @rabbita.none)
    }
    return (
      close,
      editor.commands(
        table.rows.map(row => TableAction(block, SetRowHeight(row, None))),
      ),
    )
  }
  if action == "unwrap" {
    return (close, editor.command(UnwrapContainer(block)))
  }
  let leaves = snapshot.document.leaves()
  guard leaves.iter().find_first(leaf => leaf.id == block) is Some(leaf) else {
    return (close, @rabbita.none)
  }
  if action == "indent-list" || action == "outdent-list" {
    return (
      close,
      editor.commands([
        Select(leaf.start, leaf.start),
        if action == "indent-list" {
          IndentList
        } else {
          OutdentList
        },
      ]),
    )
  }

  if action == "image" {
    return choose_image(editor, state, snapshot, AtCursor(block))
  }
  if action == "duplicate" {
    return (close, editor.commands([DuplicateBlock(block)]))
  }
  if action == "delete" {
    return (close, editor.commands([DeleteBlock(block)]))
  }
  if [
      "paragraph", "heading1", "heading2", "heading3", "quote", "bulleted-list",
      "numbered-list", "code-block", "divider",
    ].contains(action) {
    if state.surface is BlockMenu(_) &&
      !conversion_ids(snapshot, leaf).contains(action) {
      return (close, editor.focus)
    }
    let commands : Array[@core.Command] = []
    if state.surface is Slash(id, query, start, end) {
      if snapshot.selection.focus.block != id ||
        slash_state(snapshot) != Slash(id, query, start, end) {
        return (close, editor.focus)
      }
      commands.push(Replace(start, end, ""))
    }
    commands.append(type_commands(snapshot, block, action))
    return (close, editor.commands(commands))
  }
  let command : @core.Command? = match action {
    "bold" => Some(ToggleMark(Bold))
    "italic" => Some(ToggleMark(Italic))
    "underline" => Some(ToggleMark(Underline))
    "code" => Some(ToggleMark(Code))
    "undo" => Some(Undo)
    "redo" => Some(Redo)
    _ => None
  }
  (state, command.map(cmd => editor.command(cmd)).unwrap_or(@rabbita.none))
}

///|
fn insertion_kind(choice : String) -> @core.TextKind? {
  match choice {
    "paragraph" | "quote" => Some(Paragraph)
    "heading1" => Some(Heading(1))
    "heading2" => Some(Heading(2))
    "heading3" => Some(Heading(3))
    "bulleted-list" => Some(BulletedList)
    "numbered-list" => Some(NumberedList)
    "code-block" => Some(CodeBlock("moonbit"))
    "divider" => Some(Divider)
    _ => None
  }
}
