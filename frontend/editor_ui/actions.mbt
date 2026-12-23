///|
fn execute_action(
  editor : @browser.Editor,
  state : Chrome,
  action : String,
  mention~ : @rabbita.Emit[InlineTarget]? = None,
  language~ : String = "en",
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
  if action == "mobile-indent-list" || action == "mobile-outdent-list" {
    guard snapshot.selection.anchor == snapshot.selection.focus else {
      return (state, @rabbita.none)
    }
    let block = snapshot.selection.focus.block
    guard snapshot.document.block(block) is Some(Text(_, kind, _)) &&
      kind.is_list() else {
      return (state, @rabbita.none)
    }
    return (
      state,
      editor.commands([
        if action == "mobile-indent-list" {
          IndentList
        } else {
          OutdentList
        },
      ]),
    )
  }
  if action.has_prefix("inline-") {
    guard state.surface is Slash(_, _, start, end) &&
      slash_state(snapshot) == state.surface &&
      capture_inline_target(editor, snapshot, start, end) is Some(target) else {
      return (close, editor.focus)
    }
    if action == "inline-mention" {
      return (close, mention.map(open => open(target)).unwrap_or(@rabbita.none))
    }
    if action == "inline-due" {
      return open_todo_due(editor, state, snapshot, target.block, Some(target))
    }
    let form : InlineForm = match action {
      "inline-code" => Code
      "inline-math" => InsertMath
      "inline-emoji" => Emoji
      "inline-date" => Date
      "inline-time" => Time
      _ => Link
    }
    let (date_value, time_value, due_zone) = if form is Date || form is Time {
      let zone = calendar_zone()
      let now = current_calendar_fields(zone)
      (
        if form is Date {
          now[0]
        } else {
          ""
        },
        if form is Time {
          now[1]
        } else {
          ""
        },
        zone,
      )
    } else {
      ("", "", "")
    }
    return (
      {
        ..state,
        surface: InlineEditor(target, form),
        emoji_category: 0,
        date_value,
        time_value,
        due_zone,
        address: "",
        inline_text: "",
        invalid: false,
      },
      focus_inline_form(editor.id),
    )
  }
  if action == "todo-due" || action.has_prefix("todo-due:") {
    let block = if action.has_prefix("todo-due:") {
      action[9:].to_owned()
    } else if state.surface is BlockMenu(block) {
      block
    } else {
      snapshot.selection.focus.block
    }
    return open_todo_due(editor, state, snapshot, block, None)
  }
  if action == "apply-todo-due" || action == "clear-todo-due" {
    let (block, trigger) = match state.surface {
      TodoDueEditor(block, trigger) => (block, trigger)
      InlineEditor(target, Date) if action == "apply-todo-due" =>
        (target.block, Some(target))
      _ => return (state, @rabbita.none)
    }
    guard snapshot.document.block(block) is Some(Text(_, kind, _)) &&
      kind.is_todo() else {
      return (close, editor.focus)
    }
    let commands : Array[@core.Command] = []
    if trigger is Some(target) {
      guard target.resolve(editor) is Some((start, end)) else {
        return (close, editor.focus)
      }
      commands.push(Replace(start, end, ""))
    }
    let due = if action == "clear-todo-due" {
      None
    } else {
      guard draft_todo_due(state) is Some(due) else {
        return ({ ..state, invalid: true, }, @rabbita.none)
      }
      Some(due)
    }
    commands.push(SetTodoDue(block, due))
    return (close, editor.commands(commands))
  }
  if action == "apply-datetime" &&
    state.surface is InlineEditor(target, Date | Time as form) {
    let value = if form is Date {
      if state.date_value.is_empty() {
        return (state, @rabbita.none)
      }
      if state.time_value.is_empty() {
        state.date_value
      } else {
        state.date_value + " " + state.time_value
      }
    } else {
      state.time_value
    }
    if value.is_empty() {
      return (state, @rabbita.none)
    }
    guard target.resolve(editor) is Some((start, end)) else {
      return (close, editor.focus)
    }
    return (close, editor.commands([Replace(start, end, value)]))
  }
  if action == "math-block" && state.surface is Slash(id, query, start, end) {
    guard snapshot.selection.focus.block == id &&
      slash_state(snapshot) == Slash(id, query, start, end) &&
      capture_inline_target(editor, snapshot, start, end) is Some(target) else {
      return (close, editor.focus)
    }
    return (
      {
        ..state,
        surface: MathBlockEditor(AtSlash(target)),
        inline_text: "",
        invalid: false,
      },
      focus_inline_form(editor.id),
    )
  }
  let structural_menu = match state.surface {
    BlockMenu(_) | SelectionMenu(_) => true
    _ => false
  }
  if action == "math-block" && structural_menu {
    let block = match state.surface {
      BlockMenu(block) | SelectionMenu(block) => block
      _ => ""
    }
    guard snapshot.document.block(block) is Some(_) else {
      return (close, editor.focus)
    }
    return (
      {
        ..state,
        surface: MathBlockEditor(After(block)),
        inline_text: "",
        invalid: false,
      },
      focus_inline_form(editor.id),
    )
  }
  if action == "insert:math-block" || action == "insert-before:math-block" {
    let block = match state.surface {
      BlockMenu(block) | SelectionMenu(block) => block
      _ => return (close, @rabbita.none)
    }
    guard snapshot.document.block(block) is Some(_) else {
      return (close, editor.focus)
    }
    let target = if action == "insert-before:math-block" {
      Before(block)
    } else {
      After(block)
    }
    return (
      {
        ..state,
        surface: MathBlockEditor(target),
        inline_text: "",
        invalid: false,
      },
      focus_inline_form(editor.id),
    )
  }
  if action.has_prefix("choose-emoji:") {
    let glyph = action[13:].to_owned()
    let range = match state.surface {
      InlineEditor(target, Emoji) => target.resolve(editor)
      EmojiInput(_, _, start, end) if slash_state(snapshot, marker=":") ==
        state.surface => Some((start, end))
      _ => None
    }
    guard range is Some((start, end)) &&
      emoji_catalog.any(group => group.any(entry => entry.0 == glyph)) else {
      return (state, @rabbita.none)
    }
    return (close, editor.commands([Replace(start, end, glyph)]))
  }
  if action.has_prefix("selection:") {
    let choice = action[10:].to_owned()
    if choice == "edit-math" {
      guard selected_object_block(snapshot) is Some(block) &&
        snapshot.document.block(block) is Some(Text(_, MathBlock(source), _)) else {
        return (close, editor.focus)
      }
      return (
        {
          ..state,
          surface: MathBlockEditor(Existing(block)),
          inline_text: source,
          invalid: false,
        },
        focus_inline_form(editor.id),
      )
    }
    if choice == "more" {
      guard selected_object_block(snapshot) is Some(block) else {
        return (close, editor.focus)
      }
      let opened = state.surface != SelectionMenu(block)
      return (
        {
          ..state,
          surface: if opened {
            SelectionMenu(block)
          } else {
            Selection
          },
          menu: @menu.State::new(),
          menu_pointer: false,
        },
        @cmd.custom_cmd(
          _ => {
            place_surface(editor.id)
            if !opened {
              focus_selection_more(editor.id)
            }
          },
          kind=@cmd.after_render,
        ),
      )
    }
    guard choice == "delete" &&
      selection_delete_command(snapshot) is Some(command) else {
      return (close, editor.focus)
    }
    return (close, editor.commands([command]))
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
  if action == "link" || action == "unlink-preview" {
    let (start, end, address) = if state.surface
      is LinkPreview(block, offset, address) {
      guard hovered_link_range(snapshot, block, offset, address)
        is Some((start, end)) else {
        return (close, @rabbita.none)
      }
      (start, end, address)
    } else {
      guard action == "link" && snapshot.supports_inline_formatting() else {
        return (state, @rabbita.none)
      }
      let start = snapshot.document.offset_of(snapshot.selection.anchor)
      let end = snapshot.document.offset_of(snapshot.selection.focus)
      let links = selected_links(snapshot)
      match links {
        [(left, right, url)] => (left, right, url)
        _ => (start, end, "")
      }
    }
    if action == "unlink-preview" {
      return (close, editor.commands([Select(start, end), RemoveLink]))
    }
    let target = capture_inline_target(
      editor,
      snapshot,
      start.min(end),
      start.max(end),
    )
    if start == end && target is Some(target) {
      return (
        {
          ..state,
          surface: InlineEditor(target, Link),
          address: "",
          inline_text: "",
          invalid: false,
        },
        focus_inline_form(editor.id),
      )
    }
    let (anchor, focus) = (editor.capture)(start, end)
    let select = if state.surface is LinkPreview(_, _, _) {
      (editor.dispatch)(Select(start, end))
    } else {
      @rabbita.none
    }
    return (
      {
        ..state,
        surface: LinkEditor(anchor, focus, target),
        address,
        inline_text: target.map(target => target.text).unwrap_or(""),
        invalid: false,
      },
      @rabbita.batch([select, focus_inline_form(editor.id)]),
    )
  }
  if (action == "apply-code" || action == "apply-link") &&
    state.surface is InlineEditor(target, Code | Link as form) {
    let address = state.address.trim().to_owned()
    let text = if form is Link && state.inline_text.trim().is_empty() {
      address
    } else {
      state.inline_text
    }
    if (form is Link && !@core.safe_link(address)) || text.trim().is_empty() {
      return ({ ..state, invalid: true, }, @rabbita.none)
    }
    guard target.resolve(editor) is Some((start, end)) else {
      return (close, editor.focus)
    }
    let mark : @core.Mark = if form is Link { Link(address) } else { Code }
    return (close, editor.commands([InsertInline(start, end, text, mark)]))
  }
  if action == "apply-math-block" && state.surface is MathBlockEditor(block) {
    if state.inline_text.trim().is_empty() ||
      state.inline_text.length() > 4096 ||
      state.inline_text.contains("\u0000") {
      return ({ ..state, invalid: true, }, @rabbita.none)
    }
    let commands : Array[@core.Command] = match block {
      Existing(id) if snapshot.document.block(id)
        is Some(Text(_, MathBlock(_), _)) =>
        [SetMathBlock(id, state.inline_text)]
      AtSlash(target) => {
        guard target.resolve(editor) is Some((start, end)) else {
          return (close, editor.focus)
        }
        [Replace(start, end, ""), InsertMathBlock(state.inline_text)]
      }
      Before(id) | After(id) as target => {
        guard snapshot.document.block(id) is Some(_) else {
          return (close, editor.focus)
        }
        [
          InsertBlock({
            reference: id,
            kind: MathBlock(state.inline_text),
            after: target is After(_),
            quoted: false,
          }),
          ModifiedEnter,
        ]
      }
      _ => return (close, editor.focus)
    }
    return (close, editor.commands(commands))
  }
  if action == "edit-math-block" {
    let block = match state.surface {
      BlockMenu(block) | SelectionMenu(block) => block
      _ => snapshot.selection.focus.block
    }
    guard snapshot.document.block(block) is Some(Text(_, MathBlock(source), _)) else {
      return (close, editor.focus)
    }
    return (
      {
        ..state,
        surface: MathBlockEditor(Existing(block)),
        inline_text: source,
        invalid: false,
      },
      focus_inline_form(editor.id),
    )
  }
  if action == "apply-math" && state.surface is InlineEditor(target, Math) {
    if state.inline_text.trim().is_empty() {
      return ({ ..state, invalid: true, }, @rabbita.none)
    }
    guard target.resolve(editor) is Some((start, end)) else {
      return (close, editor.focus)
    }
    return (
      close,
      editor.commands([ReplaceInlineMath(start, end, state.inline_text)]),
    )
  }
  if action == "apply-math" && state.surface is InlineEditor(target, InsertMath) {
    if state.inline_text.trim().is_empty() {
      return ({ ..state, invalid: true, }, @rabbita.none)
    }
    guard target.resolve(editor) is Some((start, end)) else {
      return (close, editor.focus)
    }
    return (
      close,
      editor.commands([InsertInlineMath(start, end, state.inline_text)]),
    )
  }
  if action == "apply-link" || action == "remove-link" {
    guard state.surface is LinkEditor(anchor, focus, target) else {
      return (state, @rabbita.none)
    }
    let address = state.address.trim().to_owned()
    if action == "apply-link" && !@core.safe_link(address) {
      return ({ ..state, invalid: true, }, @rabbita.none)
    }
    if action == "apply-link" &&
      target is Some(target) &&
      target.text != state.inline_text {
      guard target.resolve(editor) is Some((start, end)) else {
        return (close, editor.focus)
      }
      let label = if state.inline_text.trim().is_empty() {
        address
      } else {
        state.inline_text
      }
      return (
        close,
        editor.commands([InsertInline(start, end, label, Link(address))]),
      )
    }
    guard (editor.resolve)(anchor, focus) is Some((start, end)) else {
      return (close, editor.focus)
    }
    let commands : Array[@core.Command] = [Select(start, end), RemoveLink]
    if action == "apply-link" {
      commands.push(ToggleMark(Link(address)))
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
    Slash(id, _, _, _) | BlockMenu(id) | SelectionMenu(id) => id
    _ =>
      if state.hovered.is_empty() {
        snapshot.selection.focus.block
      } else {
        state.hovered
      }
  }

  if action == "collapse-section" || action == "expand-section" {
    return (
      close,
      @rabbita.batch([
        (editor.set_heading_fold)((block, action == "collapse-section")),
        editor.focus,
      ]),
    )
  }
  if action == "insert:image" || action == "insert-before:image" {
    return choose_image(
      editor,
      state,
      snapshot,
      if action == "insert:image" {
        AfterBlock(block)
      } else {
        BeforeBlock(block)
      },
    )
  }
  if block_action_commands(snapshot, block, action) is Some(commands) {
    let commands = commands.copy()
    if state.surface is Slash(_, _, start, end) {
      commands.insert(0, Replace(start, end, ""))
    }
    return (
      if action == "table-header-row" || action == "table-header-column" {
        state
      } else {
        close
      },
      editor.commands(commands),
    )
  }
  let leaves = snapshot.document.leaves()
  guard leaves.iter().find_first(leaf => leaf.id == block) is Some(leaf) else {
    return (close, @rabbita.none)
  }
  if action == "open-list-content" {
    guard leaf.kind.is_list() else { return (close, editor.focus) }
    return (
      close,
      editor.commands([Select(leaf.start, leaf.start), ModifiedEnter]),
    )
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
  if action == "mermaid" && state.surface is Slash(id, query, start, end) {
    guard snapshot.selection.focus.block == id &&
      slash_state(snapshot) == Slash(id, query, start, end) else {
      return (close, editor.focus)
    }
    let commands : Array[@core.Command] = [Replace(start, end, "")]
    commands.append(type_commands(snapshot, block, action))
    commands.push(Insert(@i18n.text(language, "editor.mermaidExample")))
    return (close, editor.commands(commands))
  }
  if [
      "paragraph", "heading1", "heading2", "heading3", "heading4", "quote", "bulleted-list",
      "numbered-list", "todo-list", "code-block", "divider",
    ].contains(action) {
    if (state.surface is BlockMenu(_) || state.surface is SelectionMenu(_)) &&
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
    "strikethrough" => Some(ToggleMark(Strikethrough))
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
    "heading4" => Some(Heading(4))
    "bulleted-list" => Some(BulletedList)
    "numbered-list" => Some(NumberedList)
    "todo-list" => Some(Todo(false, 0))
    "code-block" => Some(CodeBlock("moonbit"))
    "mermaid" => Some(CodeBlock("mermaid"))
    "divider" => Some(Divider)
    _ => None
  }
}
