///|
/// Hosts supply capabilities; group order is defined once for every selection.
fn selection_control_order() -> Array[Array[String]] {
  [
    ["drag"],
    ["cut", "copy", "paste"],
    ["inline", "link", "colors"],
    ["alignment"],
    ["merge", "split", "fill", "delete", "more"],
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
    output.append(available)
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
  let attrs = @html.Attrs::build()
    .aria_label(@i18n.text(language, "editor." + action))
    .data_set("clipboard-action", action)
    .aria_keyshortcuts(
      match action {
        "copy" => "Control+c Meta+c"
        "cut" => "Control+x Meta+x"
        _ => "Control+v Meta+v"
      },
    )
  let attrs = if grid { attrs.data_set("grid-action", action) } else { attrs }
  @html.button(
    class="editor-tool",
    disabled~,
    title=@i18n.text(language, "editor." + action),
    attrs~,
    on_click=emit(action),
    glyph(action),
  )
}
