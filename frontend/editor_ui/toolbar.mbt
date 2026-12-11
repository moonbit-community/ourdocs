///|
fn commentable_selection(snapshot : @core.Snapshot) -> Bool {
  let { selection, document, .. } = snapshot
  selection.anchor.block == selection.focus.block &&
  selection.anchor.offset != selection.focus.offset &&
  document.block(selection.anchor.block) is Some(Text(_, kind, _)) &&
  !kind.is_atomic()
}

///|
fn selection_toolbar(
  id : String,
  language : String,
  view : @collab.View,
  last_color : ColorChoice,
  emit : @rabbita.Emit[ChromeMsg],
  comment~ : @rabbita.Emit[Unit]? = None,
  colors_open~ : Bool = false,
  more_open~ : Bool = false,
  clipboard_busy~ : Bool = false,
  clipboard_error~ : Bool = false,
) -> @html.Html {
  let marks = view.snapshot.selection_marks()
  let disabled = view.read_only ||
    view.composing ||
    selection_context(view.snapshot) != RichText
  let axis_tables : Set[String] = Set([])
  for leaf in view.snapshot.selected_leaves() {
    if block_table_owner(view.snapshot, leaf.id) is Some(table) {
      axis_tables.insert(table)
    }
  }
  let controls : Map[String, @html.Html] = Map([])
  if view.snapshot.can_move_text() {
    let label = @i18n.text(language, "editor.dragText")
    controls["drag"] = @html.button(
      type_="button",
      class="editor-tool editor-text-drag editor-grip-button",
      disabled=view.read_only || view.composing || clipboard_busy || colors_open,
      attrs=@html.Attrs::build()
        .tabindex(-1)
        .aria_label(label)
        .data_set("tooltip", label)
        .data_set("text-drag", id),
      @browser.drag_grip_icon(),
    )
  }
  for action in ["cut", "copy", "paste"] {
    controls[action] = clipboard_tool(
      language,
      action,
      view.read_only || view.composing || clipboard_busy,
      emit.map(action => Clipboard(action)),
    )
  }
  if selection_context(view.snapshot) == RichText {
    controls["inline"] = inline_format_tools(
      language,
      marks,
      disabled,
      emit.map(action => Action(action)),
    )
    controls["link"] = @html.button(
      class="editor-tool",
      disabled~,
      on_click=emit(Action("link")),
      attrs=@html.Attrs::build()
        .aria_label(@i18n.text(language, "editor.link"))
        .aria_pressed((!selected_links(view.snapshot).is_empty()).to_string())
        .aria_keyshortcuts("Control+k Meta+k")
        .data_set("tooltip", @i18n.text(language, "editor.link")),
      glyph("link"),
    )
    controls["colors"] = color_split_button(
      language,
      marks,
      last_color,
      colors_open,
      disabled,
      emit.map(action => Action(action)),
    )
  }
  let blocked = view.read_only || view.composing || clipboard_busy
  if comment is Some(add) && commentable_selection(view.snapshot) {
    let label = @i18n.text(language, "comments.addSelection")
    controls["comment"] = @html.button(
      type_="button",
      class="editor-tool",
      disabled=blocked || colors_open,
      on_click=add(()),
      attrs=@html.Attrs::build()
        .aria_label(label)
        .aria_keyshortcuts("Control+Alt+M Meta+Alt+M")
        .data_set("tooltip", label),
      glyph("comment"),
    )
  }
  if selection_delete_command(view.snapshot) is Some(_) {
    controls["delete"] = object_selection_tool(
      language,
      "delete",
      "editor.deleteSelection",
      "delete",
      blocked,
      emit.map(action => Action(action)),
    )
  }
  if selected_object_block(view.snapshot) is Some(block) {
    if view.snapshot.document.block(block) is Some(Text(_, MathBlock(_), _)) {
      controls["edit-math"] = object_selection_tool(
        language,
        "edit-math",
        "editor.editMathBlock",
        "math",
        blocked,
        emit.map(action => Action(action)),
      )
    }
    controls["more"] = object_selection_tool(
      language,
      "more",
      "editor.blockActions",
      "more",
      blocked,
      emit.map(action => Action(action)),
      block~,
      menu="\{id}-commands",
      expanded=more_open,
    )
  }
  let toolbar = @html.div(
    class="editor-floating editor-formatting-stack",
    attrs=panel_attrs("selection")
      .data_set("hover-lock", "")
      .data_set(
        "retain-table-axes",
        @json.to_json(axis_tables.to_array()).stringify(),
      )
      .data_set(
        "selection-direction",
        if view.snapshot.document.offset_of(view.snapshot.selection.anchor) <=
          view.snapshot.document.offset_of(view.snapshot.selection.focus) {
          "forward"
        } else {
          "backward"
        },
      ),
    [
      @html.div(
        class="editor-selection-toolbar",
        attrs=@html.Attrs::build()
          .role("toolbar")
          .aria_label(@i18n.text(language, "editor.toolbar")),
        selection_control_layout(controls),
      ),
      if clipboard_error {
        @html.p(
          class="editor-clipboard-error",
          attrs=@html.Attrs::build().role("alert"),
          @i18n.text(language, "editor.clipboardFailed"),
        )
      } else {
        @html.nothing
      },
    ],
  )
  @html.fragment([
    toolbar,
    if colors_open {
      color_popover(language, view.snapshot, emit)
    } else {
      @html.nothing
    },
  ])
}

///|
fn format_tool(
  language : String,
  key : String,
  action : String,
  visual : @html.Html,
  pressed : Bool,
  disabled : Bool,
  emit : @rabbita.Emit[String],
) -> @html.Html {
  @html.button(
    type_="button",
    class="editor-tool",
    disabled~,
    on_click=emit(action),
    attrs=@html.Attrs::build()
      .aria_label(@i18n.text(language, key))
      .data_set("format-action", action)
      .aria_keyshortcuts(
        match action {
          "bold" => "Control+b Meta+b"
          "italic" => "Control+i Meta+i"
          "underline" => "Control+u Meta+u"
          "strikethrough" => "Control+Shift+x Meta+Shift+x"
          _ => ""
        },
      )
      .aria_pressed(if pressed { "true" } else { "false" })
      .data_set("tooltip", @i18n.text(language, key)),
    visual,
  )
}
