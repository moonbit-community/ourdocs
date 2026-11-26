///|
pub fn code_language_picker(
  language : @rabbita.Val[String],
) -> @rabbita.Val[@browser.CodeLanguageRenderer] {
  let (state, emit) = @rabbita.create_pure_state(("", ""), update=(
    state,
    message : (String, String?),
  ) => {
    match message {
      (id, Some(query)) => (id, query)
      (id, None) if id == state.0 => ("", "")
      _ => state
    }
  })
  state.map2(language, (state, locale) => {
    let (active, query) = state
    let render = fn(picker : @browser.CodeLanguagePicker) {
      let open = active == picker.id
      let value = if open { query } else { "" }
      let results = if !open {
        []
      } else if query.trim().is_empty() {
        picker.options
      } else {
        let query = query.trim().to_owned().to_lower()
        let canonical = @core.normalize_code_language(query)
        let exact = picker.options
          .iter()
          .find_first(option => canonical == Some(option.0))
        let matches = picker.options.filter(option => {
          canonical != Some(option.0) &&
          (option.0.contains(query) || option.1.to_lower().contains(query))
        })
        match exact {
          Some(option) => [option, ..matches]
          None => matches
        }
      }
      @select.view(
        picker.id,
        picker.label,
        picker.value,
        picker.options,
        picker.change,
        disabled=picker.disabled,
        compact=true,
        search={
          label: @i18n.text(locale, "editor.searchCodeLanguages"),
          empty: @i18n.text(locale, "editor.noCodeLanguages"),
          value,
          change: query => emit((picker.id, Some(query))),
        },
        search_options=results,
        search_focus=focused => {
          emit((picker.id, if focused { Some("") } else { None }))
        },
        attrs=@html.Attrs::build().data_set(
          "code-language-select",
          picker.block,
        ),
      )
    }
    { identity: (active, query, locale), render, }
  })
}
