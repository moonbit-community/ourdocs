///|
pub fn mermaid_labels(
  language : @rabbita.Val[String],
) -> @rabbita.Val[@browser.MermaidLabels] {
  language.map(language => {
    layout: @i18n.text(language, "editor.mermaidLayout"),
    source: @i18n.text(language, "editor.mermaidSource"),
    split: @i18n.text(language, "editor.mermaidSplit"),
    preview: @i18n.text(language, "editor.mermaidPreview"),
    loading: @i18n.text(language, "editor.mermaidLoading"),
    invalid: @i18n.text(language, "editor.mermaidInvalid"),
    unavailable: @i18n.text(language, "editor.mermaidUnavailable"),
    edit: @i18n.text(language, "editor.mermaidEdit"),
    image: @i18n.text(language, "editor.mermaidBlock"),
    view_controls: @i18n.text(language, "editor.mermaidViewControls"),
    zoom_in: @i18n.text(language, "editor.mermaidZoomIn"),
    zoom_out: @i18n.text(language, "editor.mermaidZoomOut"),
    reset_view: @i18n.text(language, "editor.mermaidResetView"),
  })
}

///|
pub fn mermaid_layout_picker(
  picker : @browser.MermaidLayoutPicker,
) -> @html.Html {
  let selected = picker.options
    .iter()
    .find_first(option => option.0 == picker.value)
  @select.view(
    picker.id,
    picker.label,
    picker.value,
    picker.options,
    picker.change,
    disabled=picker.disabled,
    compact=true,
    show_value=false,
    prefix=glyph(
      match picker.value {
        "source" => "code-block"
        "split" => "mermaid-split"
        _ => "mermaid"
      },
    ),
    attrs=@html.Attrs::build()
      .data_set("select-align-end", "")
      .data_set(
        "tooltip",
        selected.map(option => option.1).unwrap_or(picker.label),
      ),
  )
}
