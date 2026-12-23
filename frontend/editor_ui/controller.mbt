///|
pub fn chrome(
  editor : @browser.Editor,
  language : @rabbita.Val[String],
  comment~ : @rabbita.Emit[Unit]? = None,
  mention~ : @rabbita.Emit[InlineTarget]? = None,
) -> @rabbita.Val[@html.Html] {
  let context = language.map2(editor.folded_headings, (language, folded) => {
    (language, folded)
  })
  let (state, emit) = @rabbita.create_state_with_input(
    input=context,
    init=(_, _) => {
      (
        {
          surface: Closed,
          hovered: "",
          focused: false,
          rail: "",
          rail_retiring: 0,
          clipboard_busy: false,
          clipboard_error: false,
          keyboard_open: false,
          menu: @menu.State::new(),
          menu_pointer: false,
          address: "",
          inline_text: "",
          emoji_category: 0,
          date_value: "",
          time_value: "",
          due_zone: "",
          invalid: false,
          dismissed: "",
          last_color: Highlight(default_highlight_color),
        },
        @rabbita.none,
      )
    },
    update=(state, context, msg, emit) => {
      let (current_language, folded) = context
      let (next, command) = update_chrome(
        editor, state, msg, current_language, folded, emit, mention,
      )
      (
        if rail_is_owner(editor.id) {
          rail_presence(next, (editor.read)(), msg is Tick)
        } else {
          { ..next, rail: "", rail_retiring: 0, }
        },
        command,
      )
    },
    subscriptions=(state, _, emit) => {
      @sub.batch([
        @sub.every(60, emit(Tick)),
        @browser.input_events(editor.id, emit.map(event => Input(event))),
        @menu.subscription(
          "\{editor.id}-commands",
          editor.id,
          emit.map(event => Menu(event)),
          suspended=() => is_composing(editor.id),
        ),
        @sub.custom_sub(
          "chrome:\{editor.id}",
          Local,
          ChromeBinding(
            editor,
            emit,
            if state.clipboard_busy || state.surface is ColorEditor(_, _) {
              None
            } else {
              comment
            },
          ),
          @sub.SubLoader(load_chrome),
        ),
      ])
    },
  )
  let table_tips = table_tips_view(
    editor.id + "-table-tips",
    language,
    state.map2(editor.state, (state, view) => {
      state.surface is BlockMenu(block) &&
      view.snapshot.document.table(block) is Some(_)
    }),
  )
  let block_tip = state.map2(editor.state, (state, view) => {
    guard state.surface is BlockMenu(block) else { return [] }
    let document = view.snapshot.document
    match document.block(block) {
      Some(Text(_, Paragraph, _)) => ["editor.textTipDrop"]
      Some(Text(_, Heading(_), _)) if document.heading_section(block).length() >
        1 => ["editor.headingTipMoveSection"]
      Some(Text(_, kind, _)) if kind.is_list() =>
        ["editor.listTipIndent", "editor.listTipContent"]
      _ => []
    }
  })
  let block_tips = @tips.view(
    editor.id + "-block-tips",
    language.map2(block_tip, (language, tip) => {
      tip.map(key => @html.text(@i18n.text(language, key)))
    }),
    block_tip.map(tip => !tip.is_empty()),
    language.map(language => @i18n.text(language, "editor.previousTip")),
    language.map(language => {
      (
        @i18n.text(language, "editor.copyTip"),
        @i18n.text(language, "editor.tipCopied"),
        @i18n.text(language, "editor.clipboardFailed"),
      )
    }),
  )
  let menu_tips = table_tips.map2(block_tips, (table, block) => {
    @html.fragment([table, block])
  })
  state.view4(context, editor.state, menu_tips, (state, context, view, tips) => {
    let (language, folded) = context
    @html.div(
      attrs=@html.Attrs::build()
        .data_set("editor-chrome", editor.id)
        .data_set("mobile-editor-focused", state.focused.to_string())
        .data_set("mobile-keyboard-open", state.keyboard_open.to_string()),
      [
        block_rail(
          editor.id,
          state,
          view.snapshot,
          language,
          view.read_only || view.composing,
          emit,
        ),
        if view.read_only || view.composing {
          @html.nothing
        } else {
          match state.surface {
            Selection | SelectionMenu(_) =>
              selection_toolbar(
                editor.id,
                language,
                view,
                state.last_color,
                emit,
                comment~,
                more_open=state.surface is SelectionMenu(_),
                clipboard_busy=state.clipboard_busy,
                clipboard_error=state.clipboard_error,
              )
            ColorEditor(_, _) =>
              selection_toolbar(
                editor.id,
                language,
                view,
                state.last_color,
                emit,
                comment~,
                colors_open=true,
                clipboard_busy=state.clipboard_busy,
                clipboard_error=state.clipboard_error,
              )
            _ => @html.nothing
          }
        },
        if !view.read_only && !view.composing {
          mobile_keyboard_controls(
            editor.id,
            language,
            view,
            emit,
            state.focused,
            state.keyboard_open,
            mobile_list_block(view.snapshot),
          )
        } else {
          @html.nothing
        },
        if view.read_only || view.composing {
          @html.nothing
        } else {
          match state.surface {
            Slash(_, _, _, _) | BlockMenu(_) | SelectionMenu(_) =>
              command_menu(
                editor.id,
                state,
                language,
                view.snapshot,
                emit,
                editor.images_enabled,
                mention is Some(_),
                folded,
                tips,
              )
            InlineEditor(_, Emoji) =>
              emoji_picker(
                state.inline_text,
                state.emoji_category,
                language,
                emit,
              )
            EmojiInput(_, query, start, _) =>
              emoji_picker(
                query,
                state.emoji_category,
                language,
                emit,
                inline_at=Some(start),
              )
            InlineEditor(_, Date | Time as form) =>
              datetime_popover(
                editor.id,
                state,
                form is Date,
                language,
                emit,
                snapshot=view.snapshot,
              )
            TodoDueEditor(_, _) =>
              datetime_popover(
                editor.id,
                state,
                true,
                language,
                emit,
                snapshot=view.snapshot,
              )
            LinkEditor(_, _, _) | InlineEditor(_, _) | MathBlockEditor(_) =>
              link_popover(state, language, emit)
            LinkPreview(block, offset, address) =>
              link_preview(block, offset, address, language, emit)
            PasteOptions(options) =>
              paste_options(
                options,
                language,
                emit.map(kind => PasteChoice(kind)),
              )
            _ => @html.nothing
          }
        },
      ],
    )
  })
}

///|
fn update_chrome(
  editor : @browser.Editor,
  state : Chrome,
  msg : ChromeMsg,
  language : String,
  folded : Set[String],
  emit : @rabbita.Emit[ChromeMsg],
  mention : @rabbita.Emit[InlineTarget]?,
) -> (Chrome, @rabbita.Cmd) {
  let snapshot = (editor.read)()
  let position : @rabbita.Cmd = @cmd.custom_cmd(
    _ => place_surface(editor.id),
    kind=@cmd.after_render,
  )
  match msg {
    MouseSelectionStarted =>
      (
        {
          ..state,
          surface: match state.surface {
            Selection | SelectionMenu(_) | ColorEditor(_, _) => Closed
            _ => state.surface
          },
        },
        position,
      )
    Tick | MouseSelectionFinished => {
      let disabled = !@browser.supported() || is_composing(editor.id)
      if disabled {
        return ({ ..state, surface: Closed, hovered: "", }, position)
      }
      let hovered = if snapshot.document.block(state.hovered) is Some(_) {
        state.hovered
      } else {
        ""
      }
      let next = match state.surface {
        PasteOptions(options) if (editor.paste_choice_valid)(options.token) =>
          state.surface
        TodoDueEditor(block, _) =>
          if snapshot.document.block(block) is Some(Text(_, kind, _)) &&
            kind.is_todo() {
            state.surface
          } else {
            Closed
          }
        LinkEditor(_, _, _)
        | InlineEditor(_, _)
        | MathBlockEditor(_)
        | ColorEditor(_, _) => state.surface
        LinkPreview(block, offset, address) =>
          if hovered_link_range(snapshot, block, offset, address) is Some(_) {
            state.surface
          } else {
            Closed
          }
        BlockMenu(block) | SelectionMenu(block) =>
          if snapshot.document.block(block) is Some(_) {
            state.surface
          } else {
            Closed
          }
        Slash(block, _, _, _) | EmojiInput(block, _, _, _) =>
          if !editor_focused(editor.id) && !chrome_owns_focus(editor.id) {
            Closed
          } else {
            let marker = if state.surface is Slash(_, _, _, _) {
              "/"
            } else {
              ":"
            }
            match slash_state(snapshot, marker~) {
              Slash(id, _, _, _) | EmojiInput(id, _, _, _) as next if id ==
                block => next
              _ => Closed
            }
          }
        _ =>
          if (!editor_focused(editor.id) && !chrome_owns_focus(editor.id)) ||
            is_selecting_with_mouse(editor.id) ||
            state.dismissed == selection_key(snapshot) {
            Closed
          } else if snapshot.selection.anchor != snapshot.selection.focus {
            Selection
          } else {
            Closed
          }
      }
      (
        {
          ..state,
          surface: next,
          hovered,
          focused: editor_focused(editor.id) || chrome_owns_focus(editor.id),
          menu: if next == state.surface {
            state.menu
          } else {
            let items = command_tree(
              { ..state, surface: next, },
              language,
              snapshot,
              images=editor.images_enabled,
              mentions=mention is Some(_),
              folded~,
            )
            if next is Slash(_, _, _, _) {
              @menu.update(items, @menu.State::new(), First).state
            } else {
              @menu.State::new()
            }
          },
        },
        if state.surface is PasteOptions(_) &&
          next == Closed &&
          chrome_owns_focus(editor.id) {
          editor.focus
        } else {
          position
        },
      )
    }
    Input(event) => {
      if is_composing(editor.id) {
        return ({ ..state, surface: Closed, }, position)
      }
      if event.kind == "paste-options" {
        if event.paste_options is Some(options) &&
          (editor.paste_choice_valid)(options.token) {
          return ({ ..state, surface: PasteOptions(options), }, position)
        }
        if state.surface is PasteOptions(_) {
          return (
            { ..state, surface: Closed, },
            if chrome_owns_focus(editor.id) {
              editor.focus
            } else {
              position
            },
          )
        }
      }
      if state.surface is PasteOptions(options) &&
        (
          !(editor.paste_choice_valid)(options.token) ||
          (event.kind == "blur" && !chrome_owns_focus(editor.id))
        ) {
        return (
          { ..state, surface: Closed, },
          @rabbita.batch([
            (editor.paste_choice_cancel)(options.token),
            if chrome_owns_focus(editor.id) {
              editor.focus
            } else {
              position
            },
          ]),
        )
      }
      if state.surface is LinkEditor(_, _, _) ||
        state.surface is InlineEditor(_, _) ||
        state.surface is MathBlockEditor(_) ||
        state.surface is TodoDueEditor(_, _) ||
        state.surface is ColorEditor(_, _) ||
        state.surface is BlockMenu(_) ||
        state.surface is SelectionMenu(_) {
        return (state, @rabbita.none)
      }
      let next = slash_input(state.surface, event, snapshot)
      (
        {
          ..state,
          focused: if event.kind == "focus" {
            true
          } else if event.kind == "blur" && !chrome_owns_focus(editor.id) {
            false
          } else {
            state.focused
          },
          keyboard_open: if event.kind == "blur" &&
            !chrome_owns_focus(editor.id) {
            false
          } else {
            state.keyboard_open
          },
          surface: next,
          emoji_category: if next is EmojiInput(_, _, _, _) &&
            !(state.surface is EmojiInput(_, _, _, _)) {
            0
          } else {
            state.emoji_category
          },
          dismissed: if next is Slash(_, _, _, _) {
            ""
          } else {
            state.dismissed
          },
          menu: if next == state.surface {
            state.menu
          } else {
            @menu.update(
              command_tree(
                { ..state, surface: next, },
                language,
                snapshot,
                images=editor.images_enabled,
                mentions=mention is Some(_),
                folded~,
              ),
              @menu.State::new(),
              First,
            ).state
          },
        },
        position,
      )
    }
    Clipboard(action) => {
      if state.clipboard_busy ||
        is_composing(editor.id) ||
        !["cut", "copy", "paste"].contains(action) {
        return (state, @rabbita.none)
      }
      (
        { ..state, clipboard_busy: true, clipboard_error: false, },
        (editor.clipboard)(action, emit.map(ok => ClipboardDone(action, ok))),
      )
    }
    ClipboardDone(action, ok) =>
      (
        { ..state, clipboard_busy: false, clipboard_error: !ok, },
        @rabbita.batch([
          if editor_focused(editor.id) || chrome_owns_focus(editor.id) {
            editor.focus
          } else {
            @rabbita.none
          },
          if action == "copy" {
            @copy.feedback(ok, @i18n.text(language, "editor.copied"))
          } else {
            @rabbita.none
          },
        ]),
      )
    PasteChoice(kind) =>
      if state.surface is PasteOptions(options) {
        (
          { ..state, surface: Closed, },
          @rabbita.batch([
            (editor.paste_choice)(kind, options.token),
            if chrome_owns_focus(editor.id) {
              editor.focus
            } else {
              @rabbita.none
            },
          ]),
        )
      } else {
        (state, @rabbita.none)
      }
    Menu(event) => {
      if event is Preview(block) {
        if is_composing(editor.id) {
          return (state, @rabbita.none)
        }
        return (
          {
            ..state,
            surface: BlockMenu(block),
            menu: @menu.State::new(),
            menu_pointer: true,
          },
          position,
        )
      }
      if event is Open(block, last) {
        let next = {
          ..state,
          surface: if state.surface is Selection ||
            state.surface is SelectionMenu(_) {
            SelectionMenu(block)
          } else {
            BlockMenu(block)
          },
          menu: @menu.State::new(),
          menu_pointer: false,
        }
        let items = command_tree(
          next,
          language,
          snapshot,
          images=editor.images_enabled,
          mentions=mention is Some(_),
          folded~,
        )
        return (
          {
            ..next,
            menu: @menu.update(
              items,
              next.menu,
              if last {
                Last
              } else {
                First
              },
            ).state,
          },
          position,
        )
      }
      if is_composing(editor.id) {
        return (state, @rabbita.none)
      }
      guard state.surface is BlockMenu(_) ||
        state.surface is SelectionMenu(_) ||
        state.surface is Slash(_, _, _, _) else {
        return (state, @rabbita.none)
      }
      let result = @menu.update(
        command_tree(
          state,
          language,
          snapshot,
          images=editor.images_enabled,
          mentions=mention is Some(_),
          folded~,
        ),
        state.menu,
        event,
      )
      let next = {
        ..state,
        menu: result.state,
        menu_pointer: event is Hover(_, _),
      }
      match result.effect {
        Run(action) => execute_action(editor, next, action, mention~, language~)
        Close(restore) =>
          if state.surface is SelectionMenu(_) {
            (
              { ..next, surface: Selection, },
              @cmd.custom_cmd(
                _ => {
                  place_surface(editor.id)
                  if restore {
                    focus_selection_more(editor.id)
                  }
                },
                kind=@cmd.after_render,
              ),
            )
          } else {
            (
              { ..next, surface: Closed, dismissed: selection_key(snapshot), },
              if restore {
                editor.focus
              } else {
                @rabbita.none
              },
            )
          }
        None => (next, position)
      }
    }
    Close =>
      (
        { ..state, surface: Closed, dismissed: selection_key(snapshot), },
        editor.focus,
      )
    Address(value) =>
      ({ ..state, address: value, invalid: false, }, @rabbita.none)
    InlineText(value) =>
      ({ ..state, inline_text: value, invalid: false, }, @rabbita.none)
    EmojiCategory(category) =>
      ({ ..state, emoji_category: category, }, position)
    DateValue(value) =>
      ({ ..state, date_value: value, invalid: false, }, @rabbita.none)
    TimeValue(value) =>
      ({ ..state, time_value: value, invalid: false, }, @rabbita.none)
    Action(action) => execute_action(editor, state, action, language~)
    Event(raw) => {
      let event : ChromeEvent = @json.from_json(@json.parse(raw)) catch {
        _ => return (state, @rabbita.none)
      }
      match event.kind {
        "edit-inline-math" => {
          guard !is_composing(editor.id) &&
            event.offset is Some(local_start) &&
            event.end is Some(local_end) &&
            snapshot.document
            .leaves()
            .iter()
            .find_first(leaf => {
              leaf.id == event.block && leaf.kind.supports_inline_formatting()
            })
            is Some(leaf) else {
            return (state, @rabbita.none)
          }
          let start = leaf.start + local_start
          let end = leaf.start + local_end
          guard capture_inline_target(editor, snapshot, start, end)
            is Some(target) else {
            return (state, @rabbita.none)
          }
          (
            {
              ..state,
              surface: InlineEditor(target, Math),
              inline_text: target.text,
              invalid: false,
              dismissed: "",
            },
            focus_inline_form(editor.id),
          )
        }
        "dragstart" =>
          (
            { ..state, surface: Closed, dismissed: selection_key(snapshot), },
            position,
          )
        "dragcancel" => ({ ..state, surface: Closed, }, editor.focus)
        "drop" =>
          (
            { ..state, surface: Closed, hovered: event.block, },
            editor.commands([
              block_drop_command(
                event.block,
                event.target,
                event.after,
                event.placement.unwrap_or(""),
                event.section.unwrap_or(false),
              ),
            ]),
          )
        "moveup" | "movedown" =>
          execute_action(
            editor,
            {
              ..state,
              hovered: if event.block.is_empty() {
                snapshot.selection.focus.block
              } else {
                event.block
              },
            },
            if event.kind == "moveup" {
              "move-up"
            } else {
              "move-down"
            },
          )
        "rail-lost" =>
          (
            {
              ..state,
              hovered: "",
              focused: false,
              rail: "",
              rail_retiring: 0,
              surface: Closed,
            },
            position,
          )
        "rail-focus" => ({ ..state, focused: true, }, position)
        "keyboard" =>
          ({ ..state, focused: true, keyboard_open: event.after, }, position)
        "hover" => ({ ..state, hovered: event.block, }, position)
        "surfaceclick" =>
          (
            { ..state, focused: true, surface: Closed, dismissed: "", },
            position,
          )
        "changed" => ({ ..state, dismissed: "", }, @rabbita.none)
        "link-preview" => {
          guard !is_composing(editor.id) &&
            !(state.surface is LinkEditor(_, _, _) ||
            state.surface is InlineEditor(_, _) ||
            state.surface is MathBlockEditor(_) ||
            state.surface is TodoDueEditor(_, _) ||
            state.surface is ColorEditor(_, _) ||
            state.surface is BlockMenu(_) ||
            state.surface is SelectionMenu(_) ||
            state.surface is Selection ||
            state.surface is EmojiInput(_, _, _, _) ||
            state.surface is Slash(_, _, _, _) ||
            state.surface is PasteOptions(_)) &&
            event.offset is Some(offset) &&
            hovered_link_range(snapshot, event.block, offset, event.target)
            is Some(_) else {
            return (state, @rabbita.none)
          }
          (
            {
              ..state,
              surface: LinkPreview(event.block, offset, event.target),
            },
            position,
          )
        }
        "link-leave" =>
          if state.surface is LinkPreview(_, _, _) {
            ({ ..state, surface: Closed, }, position)
          } else {
            (state, @rabbita.none)
          }
        "edit-focused-link" =>
          if event.offset is Some(offset) {
            execute_action(
              editor,
              {
                ..state,
                surface: LinkPreview(event.block, offset, event.target),
              },
              "link",
            )
          } else {
            (state, @rabbita.none)
          }
        "unhover" => ({ ..state, hovered: "", }, @rabbita.none)
        "outside" | "escape" =>
          if state.surface is PasteOptions(options) {
            let cancel = (editor.paste_choice_cancel)(options.token)
            let command = if event.kind == "escape" {
              @rabbita.batch([cancel, editor.focus])
            } else {
              cancel
            }
            (
              {
                ..state,
                focused: event.kind == "escape" && editor_focused(editor.id),
                surface: Closed,
              },
              command,
            )
          } else {
            (
              {
                ..state,
                focused: event.kind == "escape" && editor_focused(editor.id),
                surface: Closed,
                dismissed: selection_key(snapshot),
              },
              if event.kind == "escape" && is_empty_code_selected(editor.id) {
                let at = snapshot.document.offset_of(snapshot.selection.focus)
                editor.command(Select(at, at))
              } else if event.kind == "escape" {
                editor.focus
              } else {
                @rabbita.none
              },
            )
          }
        "link" => execute_action(editor, state, "link")
        "todo-due" => execute_action(editor, state, "todo-due:" + event.block)
        "choose-emoji" =>
          execute_action(editor, state, "choose-emoji:" + event.target)
        "table-block-actions" =>
          execute_action(editor, state, "block:" + event.block)
        "block" =>
          execute_action(
            editor,
            { ..state, hovered: snapshot.selection.focus.block, },
            "block",
          )
        _ => (state, @rabbita.none)
      }
    }
  }
}
