///|
#derive(Eq)
pub(all) enum Size {
  Compact
  Standard
}

///|
fn Size::class_name(self : Size) -> String {
  match self {
    Compact => "compact"
    Standard => "standard"
  }
}

///|
/// Shared text-entry control with compact and standard sizing.
pub fn view(
  value : String,
  on_input : @rabbita.Emit[String],
  size~ : Size = Standard,
  input_type~ : @html.InputType = Text,
  attrs~ : @html.Attrs = @html.Attrs::build(),
  class_~ : String = "",
  id? : String,
  name? : String,
  maxlength? : Int32,
  placeholder? : String,
  auto_complete? : String,
  autofocus~ : Bool = false,
  required~ : Bool = false,
  read_only~ : Bool = false,
  disabled~ : Bool = false,
) -> @html.Html {
  let attrs = attrs.disabled(disabled)
  let attrs = if autofocus { attrs.autofocus(true) } else { attrs }
  @html.input(
    class="ui-text-field ui-text-field-\{size.class_name()} \{class_}",
    id?,
    name?,
    value~,
    maxlength?,
    placeholder?,
    required~,
    read_only~,
    input_type~,
    auto_complete?,
    attrs~,
    on_input~,
  )
}
