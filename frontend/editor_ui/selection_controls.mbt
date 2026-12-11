///|
/// Hosts supply capabilities; group order is defined once for every selection.
fn selection_control_order() -> Array[Array[String]] {
  [
    ["drag"],
    ["cut", "copy", "paste"],
    ["inline", "link", "colors"],
    ["alignment"],
    ["comment"],
    ["merge", "split", "fill", "edit-math", "delete", "more"],
  ]
}

///|
fn selection_control_layout(
  controls : Map[String, @html.Html],
) -> Array[@html.Html] {
  let output = []
  for group in selection_control_order() {
    let available = group.filter_map(id => controls.get(id))
    if available.is_empty() {
      continue
    }
    if !output.is_empty() {
      output.push(
        @html.span(
          class="editor-tool-divider",
          attrs=@html.Attrs::build().aria_hidden("true"),
          @html.nothing,
        ),
      )
    }
    output.push(@html.div(class="editor-tool-group", available))
  }
  output
}

///|
fn clipboard_tool(
  language : String,
  action : String,
  disabled : Bool,
  emit : @rabbita.Emit[String],
  grid~ : Bool = false,
) -> @html.Html {
  let label = @i18n.text(language, "editor." + action)
  let attrs = @html.Attrs::build()
    .data_set("clipboard-action", action)
    .aria_keyshortcuts(
      match action {
        "copy" => "Control+c Meta+c"
        "cut" => "Control+x Meta+x"
        _ => "Control+v Meta+v"
      },
    )
  let attrs = if grid { attrs.data_set("grid-action", action) } else { attrs }
  if action == "copy" {
    return @copy.view(
      label,
      emit(action),
      class="editor-tool",
      attrs~,
      icon_size=18,
      disabled~,
    )
  }
  @html.button(
    class="editor-tool",
    disabled~,
    attrs=attrs.aria_label(label).data_set("tooltip", label),
    on_click=emit(action),
    glyph(action),
  )
}

///|
fn object_selection_tool(
  language : String,
  action : String,
  label : String,
  icon : String,
  disabled : Bool,
  emit : @rabbita.Emit[String],
  block~ : String = "",
  menu~ : String = "",
  expanded~ : Bool = false,
) -> @html.Html {
  let attrs = @html.Attrs::build()
    .aria_label(@i18n.text(language, label))
    .data_set("selection-action", action)
  let attrs = if action == "more" {
    attrs
    .aria_haspopup("menu")
    .aria_controls(menu)
    .aria_expanded(expanded.to_string())
    .data_set("menu-trigger", menu)
    .data_set("menu-open-on", "click")
    .data_set("menu-target", block)
  } else {
    attrs
  }
  @html.button(
    type_="button",
    class="editor-tool",
    disabled~,
    attrs=attrs.data_set("tooltip", @i18n.text(language, label)),
    on_click=emit("selection:" + action),
    glyph(icon),
  )
}
