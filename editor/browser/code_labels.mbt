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
pub(all) struct CodeLanguageRenderer {
  identity : (String, String, String)
  render : (CodeLanguagePicker) -> @html.Html
}

///|
pub impl Eq for CodeLanguageRenderer with fn equal(self, other) {
  self.identity == other.identity
}

///|
#derive(Eq)
pub(all) struct CodeViewLabels {
  filename : String
  settings : String
  line_numbers : String
  bracket_matching : String
  limit_height : String
  resize_height : String
}

///|
pub(all) struct CodeDisplayOptions {
  id : String
  block : String
  label : String
  wrap_label : String
  line_numbers_label : String
  bracket_matching_label : String
  height_label : String
  wrapped : Bool
  line_numbers : Bool
  bracket_matching : Bool
  height_limited : Bool
  disabled : Bool
  read_only : Bool
  change : @rabbita.Emit[String]
}

///|
pub impl Eq for CodeDisplayOptions with fn equal(self, other) {
  self.id == other.id &&
  self.block == other.block &&
  self.label == other.label &&
  self.wrap_label == other.wrap_label &&
  self.line_numbers_label == other.line_numbers_label &&
  self.bracket_matching_label == other.bracket_matching_label &&
  self.height_label == other.height_label &&
  self.wrapped == other.wrapped &&
  self.line_numbers == other.line_numbers &&
  self.bracket_matching == other.bracket_matching &&
  self.height_limited == other.height_limited &&
  self.disabled == other.disabled &&
  self.read_only == other.read_only
}

///|
pub(all) struct CodeSettingsRenderer {
  identity : String
  render : (CodeDisplayOptions) -> @html.Html
}

///|
pub impl Eq for CodeSettingsRenderer with fn equal(self, other) {
  self.identity == other.identity
}

///|
pub extend CodeViewLabels with Eq::{equal, not_equal}

///|
fn native_code_display_options(options : CodeDisplayOptions) -> @html.Html {
  let panel = options.id + "-panel"
  let locked = options.read_only || options.disabled
  @html.div([
    @html.button(
      type_="button",
      class="blocks-code-icon-button",
      disabled=options.disabled,
      attrs=@html.Attrs::build()
        .aria_label(options.label)
        .attribute("popovertarget", panel),
      code_settings_icon(),
    ),
    @html.div(
      id=panel,
      class="blocks-code-fallback-settings",
      attrs=@html.Attrs::build().popover("auto").aria_label(options.label),
      [
        @html.button(
          type_="button",
          disabled=locked,
          on_click=(options.change)("word-wrap"),
          attrs=@html.Attrs::build().aria_pressed(options.wrapped.to_string()),
          options.wrap_label,
        ),
        @html.button(
          type_="button",
          disabled=locked,
          on_click=(options.change)("line-numbers"),
          attrs=@html.Attrs::build().aria_pressed(
            options.line_numbers.to_string(),
          ),
          options.line_numbers_label,
        ),
        @html.button(
          type_="button",
          disabled=locked,
          on_click=(options.change)("bracket-matching"),
          attrs=@html.Attrs::build().aria_pressed(
            options.bracket_matching.to_string(),
          ),
          options.bracket_matching_label,
        ),
        @html.button(
          type_="button",
          disabled=locked,
          on_click=(options.change)("limit-height"),
          attrs=@html.Attrs::build().aria_pressed(
            options.height_limited.to_string(),
          ),
          options.height_label,
        ),
      ],
    ),
  ])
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
  if id == "text" {
    plain_text
  } else {
    @core.code_language_label(id)
  }
}
