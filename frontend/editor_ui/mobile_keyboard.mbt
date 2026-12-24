///|
fn mobile_list_block(snapshot : @core.Snapshot) -> String? {
  guard snapshot.selection.anchor == snapshot.selection.focus else {
    return None
  }
  let block = snapshot.selection.focus.block
  guard snapshot.document.block(block) is Some(Text(_, kind, _)) &&
    kind.is_list() else {
    return None
  }
  Some(block)
}

///|
fn mobile_keyboard_controls(
  id : String,
  language : String,
  view : @collab.View,
  emit : @rabbita.Emit[ChromeMsg],
  focused : Bool,
  keyboard_open : Bool,
  list_block : String?,
) -> @html.Html {
  let keyboard_label = @i18n.text(
    language,
    if keyboard_open {
      "editor.keyboard.close"
    } else {
      "editor.keyboard.open"
    },
  )
  @html.div(
    class="editor-mobile-keyboard-controls",
    attrs=@html.Attrs::build()
      .data_set("mobile-keyboard-focused", focused.to_string())
      .data_set("mobile-keyboard-open", keyboard_open.to_string()),
    [
      @html.button(
        type_="button",
        class="editor-mobile-keyboard-toggle",
        attrs=@html.Attrs::build()
          .aria_label(keyboard_label)
          .aria_pressed(keyboard_open.to_string())
          .data_set("mobile-keyboard-toggle", id)
          .on_pointerdown(event => {
            event.prevent_default()
            @rabbita.none
          }),
        on_click=@rabbita.none,
        glyph("keyboard"),
      ),
      @html.div(
        class="editor-mobile-keyboard-toolbar",
        attrs=@html.Attrs::build()
          .role("toolbar")
          .aria_label(@i18n.text(language, "editor.mobileToolbar"))
          .data_set("mobile-keyboard-toolbar", id)
          .on_pointerdown(event => {
            event.prevent_default()
            @rabbita.none
          }),
        [
          mobile_keyboard_tool(
            language,
            "editor.undo",
            "undo",
            glyph("undo"),
            !view.can_undo,
            emit,
          ),
          mobile_keyboard_tool(
            language,
            "editor.redo",
            "redo",
            glyph("redo"),
            !view.can_redo,
            emit,
          ),
          @html.span(
            class="editor-tool-divider",
            attrs=@html.Attrs::build().aria_hidden("true"),
            @html.nothing,
          ),
          format_tool(
            language,
            "editor.bold",
            "bold",
            @html.strong("B"),
            view.snapshot.selection_marks().contains(Bold),
            !view.snapshot.supports_inline_formatting(),
            emit.map(action => Action(action)),
          ),
          format_tool(
            language,
            "editor.italic",
            "italic",
            @html.em("I"),
            view.snapshot.selection_marks().contains(Italic),
            !view.snapshot.supports_inline_formatting(),
            emit.map(action => Action(action)),
          ),
          if list_block is Some(_) {
            @html.span(
              class="editor-tool-divider",
              attrs=@html.Attrs::build().aria_hidden("true"),
              @html.nothing,
            )
          } else {
            @html.nothing
          },
          if list_block is Some(_) {
            mobile_keyboard_tool(
              language,
              "editor.outdentList",
              "outdent-list",
              glyph("outdent"),
              false,
              emit,
            )
          } else {
            @html.nothing
          },
          if list_block is Some(block) &&
            view.snapshot.document.can_indent_list(block) {
            mobile_keyboard_tool(
              language,
              "editor.indentList",
              "indent-list",
              glyph("indent"),
              false,
              emit,
            )
          } else {
            @html.nothing
          },
        ],
      ),
    ],
  )
}

///|
fn mobile_keyboard_tool(
  language : String,
  label_key : String,
  action : String,
  visual : @html.Html,
  disabled : Bool,
  emit : @rabbita.Emit[ChromeMsg],
) -> @html.Html {
  let label = @i18n.text(language, label_key)
  @html.button(
    type_="button",
    class="editor-tool",
    disabled~,
    attrs=@html.Attrs::build()
      .aria_label(label)
      .data_set("mobile-editor-action", action)
      .data_set("tooltip", label)
      .on_pointerdown(event => {
        event.prevent_default()
        @rabbita.none
      }),
    on_click=emit(Action(action)),
    visual,
  )
}
