///|
pub fn code_language_picker(picker : @browser.CodeLanguagePicker) -> @html.Html {
  @select.view(
    picker.id,
    picker.label,
    picker.value,
    picker.options,
    picker.change,
    disabled=picker.disabled,
    compact=true,
    attrs=@html.Attrs::build().data_set("code-language-select", picker.block),
  )
}
