///|
fn link_preview(
  block : String,
  offset : Int32,
  address : String,
  language : String,
  emit : @rabbita.Emit[ChromeMsg],
) -> @html.Html {
  let edit = @i18n.text(language, "editor.editLink")
  let remove = @i18n.text(language, "editor.removeLink")
  @overlay.panel(
    class_="editor-floating editor-link-preview",
    attrs=panel_attrs("link-preview")
      .data_set("link-preview", "")
      .data_set("link-block", block)
      .data_set("link-offset", offset.to_string())
      .role("group")
      .aria_label(@i18n.text(language, "editor.link")),
    children=[
      @html.a(
        class="editor-link-destination",
        href=address,
        target=Blank,
        rel="noopener noreferrer",
        escape=true,
        address,
      ),
      @html.button(
        type_="button",
        class="editor-tool",
        on_click=emit(Action("link")),
        attrs=@html.Attrs::build().aria_label(edit).data_set("tooltip", edit),
        glyph("edit-link"),
      ),
      @html.button(
        type_="button",
        class="editor-tool",
        on_click=emit(Action("unlink-preview")),
        attrs=@html.Attrs::build()
          .aria_label(remove)
          .data_set("tooltip", remove),
        glyph("unlink"),
      ),
    ],
  )
}

///|
fn link_popover(
  state : Chrome,
  language : String,
  emit : @rabbita.Emit[ChromeMsg],
) -> @html.Html {
  let code = state.surface is InlineEditor(_, Code)
  let insert_math = state.surface is InlineEditor(_, InsertMath)
  let math_block = state.surface is MathBlockEditor(_)
  let inserting_math_block = match state.surface {
    MathBlockEditor(Existing(_)) => false
    MathBlockEditor(_) => true
    _ => false
  }
  let math = state.surface is InlineEditor(_, Math | InsertMath) || math_block
  let insertion = state.surface is InlineEditor(_, _)
  let show_text = insertion ||
    math_block ||
    state.surface is LinkEditor(_, _, Some(_))
  let title = @i18n.text(
    language,
    if math_block {
      if inserting_math_block {
        "editor.insertMathBlock"
      } else {
        "editor.editMathBlock"
      }
    } else if insert_math {
      "editor.insertFormula"
    } else if math {
      "editor.math"
    } else if code {
      "editor.code"
    } else if insertion {
      "editor.insertLink"
    } else {
      "editor.link"
    },
  )
  @overlay.panel(
    class_="editor-floating editor-link-popover",
    attrs=panel_attrs("link")
      .role("dialog")
      .aria_label(title)
      .data_set("link-dialog", ""),
    children=[
      @html.div(class="editor-link-heading", [
        @html.span(title),
        @html.button(
          type_="button",
          class="editor-tool",
          on_click=emit(Close),
          attrs=@html.Attrs::build().aria_label(
            @i18n.text(language, "editor.close"),
          ),
          glyph("close"),
        ),
      ]),
      @html.form(
        on_submit=emit(
          Action(
            if math_block {
              "apply-math-block"
            } else if math {
              "apply-math"
            } else if code {
              "apply-code"
            } else {
              "apply-link"
            },
          ),
        ),
        [
          if show_text {
            @html.label(class="editor-inline-field", [
              @html.span(
                @i18n.text(
                  language,
                  if code {
                    "editor.codeText"
                  } else if math {
                    "editor.mathSource"
                  } else {
                    "editor.linkText"
                  },
                ),
              ),
              if math_block {
                @html.textarea(
                  class="ui-text-field ui-text-field-compact editor-math-source",
                  value=state.inline_text,
                  maxlength=4096,
                  rows=4,
                  on_input=emit.map(value => InlineText(value)),
                  attrs=@html.Attrs::build()
                    .data_set("inline-focus", "true")
                    .aria_invalid(state.invalid.to_string())
                    .aria_label(@i18n.text(language, "editor.mathSource")),
                  @html.nothing,
                )
              } else {
                @text_field.view(
                  state.inline_text,
                  emit.map(value => InlineText(value)),
                  size=@text_field.Compact,
                  attrs=@html.Attrs::build()
                    .data_set("inline-focus", (code || math).to_string())
                    .aria_invalid(((code || math) && state.invalid).to_string())
                    .aria_label(
                      @i18n.text(
                        language,
                        if math {
                          "editor.mathSource"
                        } else if code {
                          "editor.codeText"
                        } else {
                          "editor.linkText"
                        },
                      ),
                    ),
                )
              },
            ])
          } else {
            @html.nothing
          },
          if code || math {
            @html.nothing
          } else {
            @html.label(class="editor-inline-field", [
              if show_text {
                @html.span(@i18n.text(language, "editor.link"))
              } else {
                @html.nothing
              },
              @text_field.view(
                state.address,
                emit.map(value => Address(value)),
                size=@text_field.Compact,
                placeholder=@i18n.text(language, "editor.linkPlaceholder"),
                attrs=@html.Attrs::build()
                  .data_set("inline-focus", "true")
                  .aria_label(@i18n.text(language, "editor.link"))
                  .aria_invalid(state.invalid.to_string()),
              ),
            ])
          },
          if state.invalid {
            @html.p(
              class="editor-link-error",
              attrs=@html.Attrs::build().role("alert"),
              @i18n.text(
                language,
                if math {
                  "editor.emptyMath"
                } else if code {
                  "editor.emptyCode"
                } else {
                  "editor.invalidLink"
                },
              ),
            )
          } else {
            @html.nothing
          },
          @html.div(class="editor-link-actions", [
            if insertion || math_block {
              @html.nothing
            } else {
              @html.button(
                class="editor-link-remove",
                type_="button",
                on_click=emit(Action("remove-link")),
                @i18n.text(language, "editor.removeLink"),
              )
            },
            @html.button(
              class="editor-link-apply",
              type_="submit",
              @i18n.text(
                language,
                if math_block {
                  if inserting_math_block {
                    "editor.insertMathBlockAction"
                  } else {
                    "editor.applyMathBlock"
                  }
                } else if math {
                  "editor.applyMath"
                } else if code {
                  "editor.insertCode"
                } else {
                  "editor.applyLink"
                },
              ),
            ),
          ]),
        ],
      ),
    ],
  )
}
