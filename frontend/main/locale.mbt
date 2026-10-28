///|
fn locale_component() -> (@rabbita.Val[String], @rabbita.Val[@html.Html]) {
  let (language, emit) = @rabbita.create_state_with_init(
    init=_ => {
      let language = @i18n.locale(saved_language()).id
      apply_language(language, @i18n.locale(language).tag)
      (language, @rabbita.none)
    },
    update=(_, language, _) => {
      apply_language(language, @i18n.locale(language).tag)
      (language, @rabbita.none)
    },
  )
  (language, language.view(language => language_switch(language, emit)))
}

///|
fn language_switch(
  language : String,
  emit : @rabbita.Emit[String],
) -> @html.Html {
  let choices : Array[@html.Html] = [icon("globe")]
  for index, locale in @i18n.locales {
    if index > 0 {
      choices.push(span(class="language-divider", "/"))
    }
    choices.push(
      button(
        class=if language == locale.id { "language active" } else { "language" },
        on_click=emit(locale.id),
        attrs=Attrs::build()
          .aria_pressed(if language == locale.id { "true" } else { "false" })
          .lang(locale.tag),
        locale.label,
      ),
    )
  }
  div(class="language-switch", choices)
}
