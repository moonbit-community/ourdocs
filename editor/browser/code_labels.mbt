///|
/// Inputs to the host's optional code language control.
pub(all) struct CodeLanguagePicker {
  id : String
  block : String
  label : String
  value : String
  options : Array[(String, String)]
  disabled : Bool
  change : @rabbita.Emit[String]
}

///|
fn native_code_language_picker(picker : CodeLanguagePicker) -> @html.Html {
  @html.select(
    id=picker.id,
    class="blocks-native-code-picker",
    disabled=picker.disabled,
    attrs=@html.Attrs::build()
      .aria_label(picker.label)
      .data_set("code-language-select", picker.block),
    on_change=picker.change,
    picker.options.map(option => {
      let (value, label) = option
      @html.option(value~, selected=value == picker.value, label)
    }),
  )
}

///|
/// Display names are independent of persisted parser identifiers.
fn code_language_name(id : String, plain_text : String) -> String {
  match id {
    "text" => plain_text
    "moonbit" => "MoonBit"
    "javascript" => "JavaScript"
    "typescript" => "TypeScript"
    "json" => "JSON"
    "python" => "Python"
    "bash" => "Bash"
    _ => id
  }
}
