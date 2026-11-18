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
  @html.div(
    class="editor-floating editor-link-popover",
    attrs=panel_attrs("link")
      .role("dialog")
      .aria_label(@i18n.text(language, "editor.link"))
      .data_set("link-dialog", ""),
    [
      @html.div(class="editor-link-heading", [
        @html.span(@i18n.text(language, "editor.link")),
        @html.button(
          class="editor-tool",
          on_click=emit(Close),
          attrs=@html.Attrs::build().aria_label(
            @i18n.text(language, "editor.close"),
          ),
          glyph("close"),
        ),
      ]),
      @html.form(on_submit=emit(Action("apply-link")), [
        @html.input(
          value=state.address,
          placeholder=@i18n.text(language, "editor.linkPlaceholder"),
          on_input=emit.map(value => Address(value)),
          attrs=@html.Attrs::build()
            .aria_label(@i18n.text(language, "editor.link"))
            .aria_invalid(if state.invalid { "true" } else { "false" }),
        ),
        if state.invalid {
          @html.p(
            class="editor-link-error",
            attrs=@html.Attrs::build().role("alert"),
            @i18n.text(language, "editor.invalidLink"),
          )
        } else {
          @html.nothing
        },
        @html.div(class="editor-link-actions", [
          @html.button(
            class="editor-link-remove",
            type_="button",
            on_click=emit(Action("remove-link")),
            @i18n.text(language, "editor.removeLink"),
          ),
          @html.button(
            class="editor-link-apply",
            type_="submit",
            @i18n.text(language, "editor.applyLink"),
          ),
        ]),
      ]),
    ],
  )
}
