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
  @html.div(
    class="editor-floating editor-link-preview",
    attrs=panel_attrs("link-preview")
      .data_set("link-preview", "")
      .data_set("link-block", block)
      .data_set("link-offset", offset.to_string())
      .role("group")
      .aria_label(@i18n.text(language, "editor.link")),
    [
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
  let insertion = state.surface is InlineEditor(_, _)
  let show_text = insertion || state.surface is LinkEditor(_, _, Some(_))
  let title = @i18n.text(
    language,
    if code {
      "editor.code"
    } else if insertion {
      "editor.insertLink"
    } else {
      "editor.link"
    },
  )
  @html.div(
    class="editor-floating editor-link-popover",
    attrs=panel_attrs("link")
      .role("dialog")
      .aria_label(title)
      .data_set("link-dialog", ""),
    [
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
        on_submit=emit(Action(if code { "apply-code" } else { "apply-link" })),
        [
          if show_text {
            @html.label(class="editor-inline-field", [
              @html.span(
                @i18n.text(
                  language,
                  if code {
                    "editor.codeText"
                  } else {
                    "editor.linkText"
                  },
                ),
              ),
              @html.input(
                value=state.inline_text,
                on_input=emit.map(value => InlineText(value)),
                attrs=@html.Attrs::build()
                  .data_set("inline-focus", if code { "true" } else { "false" })
                  .aria_invalid((code && state.invalid).to_string()),
              ),
            ])
          } else {
            @html.nothing
          },
          if code {
            @html.nothing
          } else {
            @html.label(class="editor-inline-field", [
              if show_text {
                @html.span(@i18n.text(language, "editor.link"))
              } else {
                @html.nothing
              },
              @html.input(
                value=state.address,
                placeholder=@i18n.text(language, "editor.linkPlaceholder"),
                on_input=emit.map(value => Address(value)),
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
                if code {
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
            if insertion {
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
                if code {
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
