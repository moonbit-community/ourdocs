///|
priv struct LinkForm {
  address : String
  invalid : Bool
} derive(Eq)

///|
priv enum LinkMsg {
  Address(String)
  Apply
}

///|
fn editor_panel(
  session : @collab.Session,
  title : String,
  language : @rabbita.Val[String],
) -> @rabbita.Val[@html.Html] {
  let editor = @browser.create(
    session,
    label=language.map(language => @i18n.text(language, title)),
    unsupported=language.map(language => {
      @i18n.text(language, "editor.unsupported")
    }),
  )
  let (link, emit) = @rabbita.create_state_with_init(
    init=_ => ({ address: "", invalid: false, }, @rabbita.none),
    update=(state, message, _) => {
      match message {
        Address(address) => ({ address, invalid: false, }, @rabbita.none)
        Apply =>
          if @core.safe_link(state.address) {
            (
              { ..state, invalid: false, },
              editor.command(ToggleMark(Link(state.address))),
            )
          } else {
            ({ ..state, invalid: true, }, @rabbita.none)
          }
      }
    },
  )
  let toolbar = editor.state.view3(language, link, (state, language, link) => {
    let snapshot = state.snapshot
    let disabled = state.read_only || state.composing
    let quoted = !snapshot.document.quote_paths()[snapshot.selection.focus.block].is_empty()
    let kind = snapshot.document
      .leaves()
      .filter(leaf => leaf.id == snapshot.selection.focus.block)[0].kind
    let choices : Array[(@core.TextKind, String)] = [
      (Paragraph, "editor.paragraph"),
      (Heading(1), "editor.heading1"),
      (Heading(2), "editor.heading2"),
      (Heading(3), "editor.heading3"),
    ]
    @html.div(class="panel-controls", [
      @html.div(
        class="format-toolbar",
        attrs=@html.Attrs::build()
          .role("group")
          .aria_label(@i18n.text(language, "editor.toolbar"))
          .data_set("editor-toolbar", ""),
        [
          @html.select(
            disabled~,
            attrs=@html.Attrs::build().aria_label(
              @i18n.text(language, "editor.paragraph"),
            ),
            on_change=@cmd.Emit(value => {
              editor.command(
                SetKind(
                  match value {
                    "1" => Heading(1)
                    "2" => Heading(2)
                    "3" => Heading(3)
                    _ => Paragraph
                  },
                ),
              )
            }),
            choices.map(choice => {
              let (option, key) = choice
              @html.option(
                value=match option {
                  Paragraph => "0"
                  Heading(n) => n.to_string()
                },
                selected=option == kind,
                @i18n.text(language, key),
              )
            }),
          ),
          tool(
            editor,
            language,
            "editor.bold",
            "B",
            ToggleMark(Bold),
            snapshot.marks.contains(Bold),
            disabled,
          ),
          tool(
            editor,
            language,
            "editor.italic",
            "I",
            ToggleMark(Italic),
            snapshot.marks.contains(Italic),
            disabled,
          ),
          tool(
            editor,
            language,
            "editor.code",
            "</>",
            ToggleMark(Code),
            snapshot.marks.contains(Code),
            disabled,
          ),
          tool(
            editor,
            language,
            "editor.quote",
            "editor.quote",
            ToggleQuote,
            quoted,
            disabled,
          ),
          tool(
            editor,
            language,
            "editor.undo",
            "editor.undo",
            Undo,
            false,
            !state.can_undo,
          ),
          tool(
            editor,
            language,
            "editor.redo",
            "editor.redo",
            Redo,
            false,
            !state.can_redo,
          ),
        ],
      ),
      @html.form(class="link-form", on_submit=emit(Apply), [
        @html.label(@i18n.text(language, "editor.link")),
        @html.input(
          value=link.address,
          placeholder=@i18n.text(language, "editor.linkPlaceholder"),
          read_only=disabled,
          on_input=emit.map(value => Address(value)),
          attrs=@html.Attrs::build()
            .aria_label(@i18n.text(language, "editor.link"))
            .aria_invalid(if link.invalid { "true" } else { "false" }),
        ),
        @html.button(
          class="text-button",
          type_="submit",
          disabled~,
          @i18n.text(language, "editor.applyLink"),
        ),
        @html.button(
          class="text-button",
          type_="button",
          disabled~,
          on_click=editor.command(RemoveLink),
          @i18n.text(language, "editor.removeLink"),
        ),
      ]),
      if link.invalid {
        @html.p(
          class="field-error",
          attrs=@html.Attrs::build().role("alert"),
          @i18n.text(language, "editor.invalidLink"),
        )
      } else {
        @html.nothing
      },
    ])
  })
  let body = editor.view.view2(toolbar, (view, toolbar) => {
    @html.div([toolbar, view])
  })
  editor.state.view3(language, body, (state, language, body) => {
    @html.section(
      class="editor-panel",
      attrs=@html.Attrs::build().data_set("editor-panel", title),
      [
        @html.header(class="panel-header", [
          @html.div([
            @html.h2(@i18n.text(language, title)),
            @html.p(@i18n.text(language, "editor.local")),
          ]),
          @html.button(
            class="text-button",
            on_click=(editor.dispatch)(SetReadOnly(!state.read_only)),
            attrs=@html.Attrs::build().aria_pressed(
              if state.read_only {
                "true"
              } else {
                "false"
              },
            ),
            @i18n.text(
              language,
              if state.read_only {
                "editor.makeEditable"
              } else {
                "editor.makeReadOnly"
              },
            ),
          ),
        ]),
        body,
        @html.footer(class="panel-footer", [
          @html.span(
            @i18n.text(
              language,
              if state.read_only {
                "editor.readOnly"
              } else {
                "editor.writing"
              },
            ),
          ),
          @html.details([
            @html.summary(@i18n.text(language, "editor.model")),
            @html.pre(
              @html.code(state.snapshot.document.to_json().stringify(indent=2)),
            ),
          ]),
        ]),
      ],
    )
  })
}

///|
fn tool(
  editor : @browser.Editor,
  language : String,
  key : String,
  visual : String,
  command : @core.Command,
  pressed : Bool,
  disabled : Bool,
) -> @html.Html {
  @html.button(
    class="tool",
    disabled~,
    title=@i18n.text(language, key),
    on_click=editor.command(command),
    attrs=@html.Attrs::build()
      .aria_label(@i18n.text(language, key))
      .aria_pressed(if pressed { "true" } else { "false" }),
    if visual.has_prefix("editor.") {
      @html.text(@i18n.text(language, visual))
    } else if key == "editor.bold" {
      @html.strong(visual)
    } else if key == "editor.italic" {
      @html.em(visual)
    } else {
      @html.code(visual)
    },
  )
}
