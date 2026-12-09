///|
/// Selection hosts share controls and provide their own formatting commands.
fn inline_format_tools(
  language : String,
  marks : Array[@core.Mark],
  disabled : Bool,
  emit : @rabbita.Emit[String],
) -> @html.Html {
  @html.fragment([
    format_tool(
      language,
      "editor.bold",
      "bold",
      @html.strong("B"),
      marks.contains(Bold),
      disabled,
      emit,
    ),
    format_tool(
      language,
      "editor.italic",
      "italic",
      @html.em("I"),
      marks.contains(Italic),
      disabled,
      emit,
    ),
    format_tool(
      language,
      "editor.underline",
      "underline",
      glyph("underline"),
      marks.contains(Underline),
      disabled,
      emit,
    ),
    format_tool(
      language,
      "editor.strikethrough",
      "strikethrough",
      glyph("strikethrough"),
      marks.contains(Strikethrough),
      disabled,
      emit,
    ),
    format_tool(
      language,
      "editor.code",
      "code",
      @html.code("</>"),
      marks.contains(Code),
      disabled,
      emit,
    ),
  ])
}

///|
fn color_split_button(
  language : String,
  marks : Array[@core.Mark],
  last_color : ColorChoice,
  colors_open : Bool,
  disabled : Bool,
  emit : @rabbita.Emit[String],
) -> @html.Html {
  let background_action = last_color.is_background()
  let active_color = mark_color(marks, background_action)
  let foreground = mark_color_css(marks, false)
  let background = mark_color_css(marks, true)
  let default_ink = "var(--blocks-ink, #1f2329)"
  let preview = (if background_action { background } else { foreground }).unwrap_or(
    last_color.css_value(),
  )
  let primary_label = @i18n.text(
    language,
    if active_color is Some(_) {
      if background_action {
        "editor.clearBackground"
      } else {
        "editor.clearTextColor"
      }
    } else {
      "editor.applyColor"
    },
  )
  toolbar_split_button(
    @i18n.text(language, "editor.colors"),
    primary_label,
    "apply-color",
    if background_action {
      text_color_sample(foreground.unwrap_or(default_ink), background=preview)
    } else {
      text_color_sample(preview, background?)
    },
    @i18n.text(language, "editor.colors"),
    "colors",
    colors_open,
    active_color is Some(_),
    disabled,
    emit,
    touch_visual=text_color_sample(
      foreground.unwrap_or(default_ink),
      background?,
    ),
    class_="editor-color-split",
    primary_class_="editor-color-apply",
    menu_class_="editor-color-menu",
    popup="dialog",
  )
}

///|
/// A split control has one direct action and a separate, full-group menu hover.
fn toolbar_split_button(
  label : String,
  primary_label : String,
  primary_action : String,
  primary_visual : @html.Html,
  menu_label : String,
  menu_action : String,
  expanded : Bool,
  pressed : Bool,
  disabled : Bool,
  emit : @rabbita.Emit[String],
  touch_visual~ : @html.Html,
  class_~ : String = "",
  primary_class_~ : String = "",
  menu_class_~ : String = "",
  popup~ : String = "menu",
  menu_attrs~ : @html.Attrs = @html.Attrs::build(),
) -> @html.Html {
  @html.div(
    class="editor-split-button " + class_,
    attrs=@html.Attrs::build().role("group").aria_label(label),
    [
      @html.button(
        class="editor-tool editor-split-primary " + primary_class_,
        disabled~,
        attrs=@html.Attrs::build()
          .aria_label(primary_label)
          .aria_pressed(pressed.to_string())
          .data_set("format-action", primary_action)
          .data_set("tooltip", primary_label),
        on_click=emit(primary_action),
        primary_visual,
      ),
      @html.button(
        class="editor-tool editor-split-menu " + menu_class_,
        disabled~,
        attrs=menu_attrs
          .aria_label(menu_label)
          .aria_haspopup(popup)
          .aria_expanded(expanded.to_string())
          .data_set("format-action", menu_action)
          .data_set("tooltip", menu_label),
        on_click=emit(menu_action),
        [
          glyph("chevron"),
          @html.span(class="editor-split-touch-icon", touch_visual),
        ],
      ),
    ],
  )
}
