///|
priv enum CodeMenuMsg {
  OpenCodeMenu(@browser.CodeDisplayOptions, Bool)
  CodeMenuEvent(@menu.Event)
}

///|
#derive(Eq)
priv struct CodeMenuState {
  trigger : String
  options : @browser.CodeDisplayOptions?
  menu : @menu.State
}

///|
fn code_setting_items(
  options : @browser.CodeDisplayOptions,
) -> Array[@menu.Item] {
  let disabled = options.read_only || options.disabled
  [
    @menu.Item::new(
      "word-wrap",
      options.wrap_label,
      checked=Some(options.wrapped),
      disabled~,
    ),
    @menu.Item::new(
      "line-numbers",
      options.line_numbers_label,
      checked=Some(options.line_numbers),
      disabled~,
    ),
    @menu.Item::new(
      "bracket-matching",
      options.bracket_matching_label,
      checked=Some(options.bracket_matching),
      disabled~,
    ),
    @menu.Item::new(
      "limit-height",
      options.height_label,
      checked=Some(options.height_limited),
      disabled~,
    ),
  ]
}

///|
pub fn code_display_options(
  language : @rabbita.Val[String],
) -> @rabbita.Val[@browser.CodeSettingsRenderer] {
  let menu_id = next_code_settings_menu()
  let (state, emit) = @rabbita.create_state(
    CodeMenuState::{ trigger: "", options: None, menu: @menu.State::new(), },
    update=(state, message, _) => {
      let sync = @cmd.custom_cmd(
        _ => @menu.sync(menu_id),
        kind=@cmd.after_render,
      )
      let close = { ..state, trigger: "", options: None, }
      match message {
        OpenCodeMenu(options, last) =>
          if options.disabled {
            (close, sync)
          } else if state.trigger == options.id {
            (close, sync)
          } else {
            (
              {
                trigger: options.id,
                options: Some(options),
                menu: @menu.update(
                  code_setting_items(options),
                  @menu.State::new(),
                  if last {
                    Last
                  } else {
                    First
                  },
                ).state,
              },
              sync,
            )
          }
        CodeMenuEvent(event) => {
          guard state.options is Some(options) else {
            return (state, @rabbita.none)
          }
          let result = @menu.update(
            code_setting_items(options),
            state.menu,
            event,
          )
          match result.effect {
            Run(action) =>
              ({ ..state, menu: result.state, }, (options.change)(action))
            Close(restore) =>
              (
                close,
                @cmd.custom_cmd(
                  _ => {
                    @menu.sync(menu_id)
                    if restore {
                      focus_code_menu_trigger(state.trigger)
                    }
                  },
                  kind=@cmd.after_render,
                ),
              )
            None => ({ ..state, menu: result.state, }, sync)
          }
        }
      }
    },
    subscriptions=(_, emit) => {
      @menu.subscription(menu_id, "", emit.map(event => CodeMenuEvent(event)))
    },
  )
  state.map2(language, (state, language) => {
    let render = fn(options : @browser.CodeDisplayOptions) {
      let open = state.trigger == options.id && !options.disabled
      @html.div(class="blocks-code-settings", [
        @html.button(
          type_="button",
          id=options.id,
          class="blocks-code-icon-button",
          disabled=options.disabled,
          on_click=emit(OpenCodeMenu(options, false)),
          attrs=@html.Attrs::build()
            .data_set("code-settings", options.block)
            .data_set("menu-trigger", menu_id)
            .data_set("menu-target", options.id)
            .data_set("menu-open-on", "host")
            .data_set("tooltip", options.label)
            .aria_label(options.label)
            .aria_controls(menu_id)
            .aria_haspopup("menu")
            .aria_expanded(open.to_string())
            .on_keydown(event => {
              if !event.is_composing() &&
                (event.key() == "ArrowDown" || event.key() == "ArrowUp") {
                event.prevent_default()
                emit(OpenCodeMenu(options, event.key() == "ArrowUp"))
              } else {
                @rabbita.none
              }
            }),
          @browser.code_settings_icon(),
        ),
        if open {
          @menu.view(
            menu_id,
            code_setting_items(options),
            state.menu,
            emit.map(event => CodeMenuEvent(event)),
            sheet_labels=(
              @i18n.text(language, "navigation.back"),
              @i18n.text(language, "editor.close"),
            ),
            class_="editor-floating blocks-code-settings-menu",
            attrs=@html.Attrs::build()
              .data_set("menu-anchor", "trigger")
              .data_set("menu-target", options.id)
              .data_set("menu-align", "end")
              .data_set("menu-focus", "keyboard"),
            label=options.label,
            heading=@html.text(options.label),
            icon=glyph,
          )
        } else {
          @html.nothing
        },
      ])
    }
    {
      identity: menu_id + ":" + state.trigger + ":" + state.menu.active_id(0),
      render,
    }
  })
}

///|
extern "js" fn next_code_settings_menu() -> String =
  #|()=>{const key=Symbol.for('ourdocs.code-settings-id');document[key]=(document[key]||0)+1;return 'code-settings-'+document[key];}

///|
extern "js" fn focus_code_menu_trigger(id : String) -> Unit =
  #|id=>document.getElementById(id)?.focus({preventScroll:true})
