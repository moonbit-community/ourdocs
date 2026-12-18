///|
/// Shared visual surface for non-modal menus and popover panels.
pub fn panel(
  class_~ : String,
  attrs~ : @html.Attrs = @html.Attrs::build(),
  children~ : Array[@html.Html],
) -> @html.Html {
  @html.div(class="ui-overlay-panel " + class_, attrs~, children)
}
