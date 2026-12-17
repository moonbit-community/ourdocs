///|
pub(all) struct Search {
  label : String
  empty : String
  value : String
  change : @rabbita.Emit[String]
}

///|
/// Render a controlled single-choice dropdown. `id` must be unique on the page.
pub fn view(
  id : String,
  label : String,
  value : String,
  options : Array[(String, String)],
  change : @rabbita.Emit[String],
  disabled~ : Bool = false,
  compact~ : Bool = false,
  prefix~ : @html.Html = @html.nothing,
  chevron? : @html.Html,
  show_value~ : Bool = true,
  search? : Search,
  search_options? : Array[(String, String)],
  search_focus? : @rabbita.Emit[Bool],
  attrs~ : @html.Attrs = @html.Attrs::build(),
) -> @html.Html {
  let list = id + "-options"
  let panel = id + "-panel"
  let selected = options
    .iter()
    .find_first(entry => entry.0 == value)
    .map(entry => entry.1)
    .unwrap_or(value)
  let visible = if search_options is Some(results) {
    results
  } else if search is Some(field) {
    let query = field.value.to_lower()
    options
    .iter()
    .filter(entry => entry.1.to_lower().contains(query))
    .take(80)
    .to_array()
  } else {
    options
  }
  @html.div(class="ui-select", [
    @html.button(
      id~,
      type_="button",
      class=if compact {
        "ui-select-trigger compact"
      } else {
        "ui-select-trigger"
      },
      disabled=disabled || options.is_empty(),
      attrs=attrs
        .data_set("ui-select-trigger", "")
        .role(if search is Some(_) { "button" } else { "combobox" })
        .aria_label(label)
        .aria_haspopup("listbox")
        .aria_controls(list)
        .data_set("ui-select-panel-id", panel)
        .aria_expanded("false"),
      [
        prefix,
        if show_value {
          @html.span(class="ui-select-value", selected)
        } else {
          @html.nothing
        },
        @html.span(
          class=if chevron is Some(_) {
            "ui-select-chevron"
          } else {
            "ui-select-chevron ui-select-chevron-default"
          },
          attrs=@html.Attrs::build().aria_hidden("true"),
          chevron.unwrap_or(@html.nothing),
        ),
      ],
    ),
    @overlay.panel(
      class_="ui-select-options",
      attrs=@html.Attrs::build()
        .id(panel)
        .data_set("ui-select-options", "")
        .popover("manual"),
      children=[
        if search is Some(field) {
          let attrs = @html.Attrs::build()
            .data_set("ui-select-search", "")
            .role("combobox")
            .aria_label(field.label)
            .aria_autocomplete("list")
            .aria_expanded("false")
            .aria_controls(list)
          let attrs = if search_focus is Some(emit) {
            attrs.on_focus(_ => emit(true)).on_blur(_ => emit(false))
          } else {
            attrs
          }
          @text_field.view(
            field.value,
            field.change,
            size=@text_field.Compact,
            placeholder=field.label,
            class_="ui-select-search",
            attrs~,
          )
        } else {
          @html.nothing
        },
        @html.div(
          id=list,
          class="ui-select-list",
          attrs=@html.Attrs::build().role("listbox").aria_label(label),
          visible.mapi((index, option) => {
            @html.button(
              id="\{list}-\{index}",
              type_="button",
              class="ui-select-option",
              attrs=@html.Attrs::build()
                .role("option")
                .tabindex(-1)
                .aria_selected((option.0 == value).to_string())
                .data_set("value", option.0),
              on_click=change(option.0),
              [
                @html.span(option.1),
                @html.span(
                  class="ui-select-check",
                  attrs=@html.Attrs::build().aria_hidden("true"),
                  @html.nothing,
                ),
              ],
            )
          }),
        ),
        if search is Some(field) &&
          visible.is_empty() &&
          (search_focus is None || !field.value.is_empty()) {
          @html.p(
            class="ui-select-empty",
            attrs=@html.Attrs::build().role("status"),
            field.empty,
          )
        } else {
          @html.nothing
        },
      ],
    ),
  ])
}
