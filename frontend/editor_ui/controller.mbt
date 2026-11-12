///|
pub fn chrome(
  editor : @browser.Editor,
  language : @rabbita.Val[String],
) -> @rabbita.Val[@html.Html] {
  let (state, emit) = @rabbita.create_state_with_input(
    input=language,
    init=(_, _) => {
      (
        {
          surface: Closed,
          hovered: "",
          focused: false,
          selected: 0,
          address: "",
          invalid: false,
          dismissed: "",
          last_color: Highlight(default_highlight_color),
        },
        @rabbita.none,
      )
    },
    update=(state, current_language, msg, _) => {
      update_chrome(editor, state, msg, current_language)
    },
    subscriptions=(_, _, emit) => {
      @sub.batch([
        @sub.every(60, emit(Tick)),
        @sub.custom_sub(
          "chrome:\{editor.id}",
          Local,
          ChromeBinding(editor.id, emit),
          @sub.SubLoader(load_chrome),
        ),
      ])
    },
  )
  state.view3(language, editor.state, (state, language, view) => {
    @html.div(attrs=@html.Attrs::build().data_set("editor-chrome", editor.id), [
      block_rail(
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
          Selection => selection_toolbar(language, view, state.last_color, emit)
          ColorEditor(_, _) =>
            selection_toolbar(
              language,
              view,
              state.last_color,
              emit,
              colors_open=true,
            )
          Slash(_, _, _, _) | BlockMenu(_) | TypeMenu(_) =>
            command_menu(
              state,
              language,
              view.snapshot,
              emit,
              editor.images_enabled,
            )
          LinkEditor(_, _) => link_popover(state, language, emit)
          Closed => @html.nothing
        }
      },
    ])
  })
}

///|
fn update_chrome(
  editor : @browser.Editor,
  state : Chrome,
  msg : ChromeMsg,
  language : String,
) -> (Chrome, @rabbita.Cmd) {
  let snapshot = (editor.read)()
  let position : @rabbita.Cmd = @cmd.custom_cmd(
    _ => place_surface(editor.id),
    kind=@cmd.after_render,
  )
  match msg {
    Tick => {
      let disabled = !@browser.supported() || is_composing(editor.id)
      if disabled {
        return ({ ..state, surface: Closed, hovered: "", }, position)
      }
      let hovered = if snapshot.document
        .leaves()
        .any(leaf => leaf.id == state.hovered) {
        state.hovered
      } else {
        ""
      }
      let next = match state.surface {
        LinkEditor(_, _) | ColorEditor(_, _) => state.surface
        BlockMenu(block) | TypeMenu(block) =>
          if snapshot.document.leaves().any(leaf => leaf.id == block) {
            state.surface
          } else {
            Closed
          }
        _ =>
          if !editor_focused(editor.id) && !chrome_owns_focus(editor.id) {
            Closed
          } else if state.dismissed == selection_key(snapshot) {
            Closed
          } else {
            match slash_state(snapshot) {
              Closed =>
                if snapshot.selection.anchor != snapshot.selection.focus {
                  Selection
                } else {
                  Closed
                }
              slash => slash
            }
          }
      }
      (
        {
          ..state,
          surface: next,
          hovered,
          focused: editor_focused(editor.id) || chrome_owns_focus(editor.id),
          selected: if next == state.surface {
            state.selected
          } else {
            0
          },
        },
        position,
      )
    }
    Close =>
      (
        { ..state, surface: Closed, dismissed: selection_key(snapshot), },
        editor.focus,
      )
    Address(value) =>
      ({ ..state, address: value, invalid: false, }, @rabbita.none)
    Action(action) => execute_action(editor, state, action)
    Event(raw) => {
      let event : ChromeEvent = @json.from_json(@json.parse(raw)) catch {
        _ => return (state, @rabbita.none)
      }
      match event.kind {
        "dragstart" =>
          (
            { ..state, surface: Closed, dismissed: selection_key(snapshot), },
            position,
          )
        "dragcancel" => ({ ..state, surface: Closed, }, editor.focus)
        "drop" =>
          (
            { ..state, surface: Closed, hovered: event.block, },
            editor.commands([MoveBlock(event.block, event.target, event.after)]),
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
        "hover" => ({ ..state, hovered: event.block, }, position)
        "surfaceclick" =>
          ({ ..state, surface: Closed, dismissed: "", }, position)
        "changed" => ({ ..state, dismissed: "", }, @rabbita.none)
        "unhover" => ({ ..state, hovered: "", }, @rabbita.none)
        "ArrowLeft" | "escape" if state.surface is TypeMenu(block) =>
          ({ ..state, surface: BlockMenu(block), selected: 0, }, position)
        "ArrowRight" => {
          let items = menu_items(
            state,
            language,
            snapshot,
            images=editor.images_enabled,
          )
          if !items.is_empty() &&
            items[state.selected.min(items.length() - 1)].id == "turn" {
            execute_action(editor, state, "turn")
          } else {
            (state, @rabbita.none)
          }
        }
        "outside" | "escape" =>
          (
            { ..state, surface: Closed, dismissed: selection_key(snapshot), },
            if event.kind == "escape" {
              editor.focus
            } else {
              @rabbita.none
            },
          )
        "link" => execute_action(editor, state, "link")
        "block" =>
          execute_action(
            editor,
            { ..state, hovered: snapshot.selection.focus.block, },
            "block",
          )
        "Enter" | "Tab" => {
          let items = menu_items(
            state,
            language,
            snapshot,
            images=editor.images_enabled,
          )
          if items.is_empty() {
            (state, @rabbita.none)
          } else {
            execute_action(
              editor,
              state,
              items[state.selected.min(items.length() - 1)].id,
            )
          }
        }
        "ArrowDown" | "ArrowUp" | "Home" | "End" => {
          let count = menu_items(
            state,
            language,
            snapshot,
            images=editor.images_enabled,
          ).length()
          if count == 0 {
            return (state, @rabbita.none)
          }
          let next = match event.kind {
            "Home" => 0
            "End" => count - 1
            "ArrowUp" => (state.selected + count - 1) % count
            _ => (state.selected + 1) % count
          }
          ({ ..state, selected: next, }, position)
        }
        _ => (state, @rabbita.none)
      }
    }
  }
}
