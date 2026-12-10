///|
fn mark_color(marks : Array[@core.Mark], background : Bool) -> String? {
  marks
  .iter()
  .filter_map(mark => {
    match mark {
      Foreground(color) if !background => Some(color.key())
      Background(color) if background => Some(color.key())
      _ => None
    }
  })
  .next()
}

///|
fn text_color_sample(color : String, background? : String) -> @html.Html {
  let attrs = @html.Attrs::build().aria_hidden("true").style("color", color)
  @html.span(
    class="editor-color-sample",
    attrs=if background is Some(background) {
      attrs.style("background-color", background)
    } else {
      attrs
    },
    glyph("text-color"),
  )
}

///|
fn background_color_sample(color : String?) -> @html.Html {
  @html.span(
    class="editor-background-swatch",
    attrs=@html.Attrs::build()
      .aria_hidden("true")
      .style(
        "background-color",
        color.unwrap_or("var(--blocks-paper, #ffffff)"),
      ),
    if color is None {
      glyph("color-clear")
    } else {
      @html.nothing
    },
  )
}

///|
fn mark_color_css(marks : Array[@core.Mark], background : Bool) -> String? {
  marks
  .iter()
  .filter_map(mark => {
    match mark {
      Foreground(color) if !background => Some(color.css_value())
      Background(color) if background => Some(color.css_value())
      _ => None
    }
  })
  .next()
}

///|
let text_colors : Array[@core.TextColor] = [
  Gray,
  Red,
  Orange,
  Yellow,
  Green,
  Blue,
  Purple,
]

///|
let background_colors : Array[@core.BackgroundColor] = [
  LightGray,
  LightRed,
  LightOrange,
  LightYellow,
  LightGreen,
  LightBlue,
  LightPurple,
  Gray,
  DarkGray,
  Red,
  Orange,
  Yellow,
  Green,
  Blue,
  Purple,
]

///|
fn color_popover(
  language : String,
  snapshot : @core.Snapshot,
  emit : @rabbita.Emit[ChromeMsg],
) -> @html.Html {
  let runs = snapshot
    .fragment()
    .map(fragment => {
      @core.Document::{ blocks: fragment.blocks, }
      .leaves()
      .iter()
      .flat_map(leaf => leaf.runs.iter())
      .to_array()
    })
    .unwrap_or([])
  color_palette(
    language,
    snapshot.selection_marks(),
    runs,
    emit.map(action => Action(action)),
  )
}

///|
/// All selection scopes share palette labels, swatches and mixed-state semantics.
fn color_palette(
  language : String,
  marks : Array[@core.Mark],
  runs : Array[@core.Run],
  emit : @rabbita.Emit[String],
  attrs~ : @html.Attrs = @html.Attrs::build(),
  class_~ : String = "",
) -> @html.Html {
  @overlay.panel(
    class_="editor-floating editor-color-popover " + class_,
    attrs=attrs
      .role("dialog")
      .aria_label(@i18n.text(language, "editor.colors"))
      .data_set("color-dialog", ""),
    children=[
      ..[false, true].map(background => {
        let current = mark_color(marks, background)
        let mixed = current is None &&
          runs.any(run => mark_color(run.marks, background) is Some(_))
        let palette = if background {
          [
            ("default", "var(--blocks-paper, #ffffff)"),
            ..background_colors.map(color => (color.key(), color.css_value())),
          ]
        } else {
          [
            ("default", "var(--blocks-ink, #1f2329)"),
            ..text_colors.map(color => (color.key(), color.css_value())),
          ]
        }
        let heading = @i18n.text(
          language,
          if background {
            "editor.backgroundColor"
          } else {
            "editor.textColor"
          },
        )
        @html.div(class="editor-color-group", [
          @html.div(class="editor-color-heading", @html.text(heading)),
          @html.div(
            class="editor-color-options",
            attrs=@html.Attrs::build().role("radiogroup").aria_label(heading),
            palette.map(item => {
              let (name, color) = item
              let selected = if name == "default" {
                current is None && !mixed
              } else {
                current == Some(name)
              }
              let label = @i18n.text(
                language,
                if background {
                  "editor.backgroundColorOption"
                } else {
                  "editor.textColorOption"
                },
                params={ "color": @i18n.text(language, "editor.color.\{name}") },
              )
              @html.button(
                class="editor-color-option",
                on_click=emit(
                  (if background { "background:" } else { "foreground:" }) +
                  name,
                ),
                attrs=@html.Attrs::build()
                  .role("radio")
                  .aria_label(label)
                  .aria_checked(if selected { "true" } else { "false" })
                  .tabindex(
                    if selected ||
                      (
                        name == "default" &&
                        !palette.any(item => current == Some(item.0))
                      ) {
                      0
                    } else {
                      -1
                    },
                  )
                  .data_set("color-value", name)
                  .data_set("tooltip", label),
                if background {
                  background_color_sample(
                    if name == "default" {
                      None
                    } else {
                      Some(color)
                    },
                  )
                } else {
                  text_color_sample(color)
                },
              )
            }),
          ),
        ])
      }),
      @html.button(
        class="editor-colors-reset",
        on_click=emit("reset-colors"),
        @i18n.text(language, "editor.resetColors"),
      ),
    ],
  )
}
