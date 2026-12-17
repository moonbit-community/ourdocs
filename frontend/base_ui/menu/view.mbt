///|
/// Presentation is shared; command IDs and translated item content belong to hosts.
/// Supply href for leaf items that navigate to another page.
/// A radio group wraps consecutive root items for horizontal presentation.
pub fn view(
  id : String,
  items : Array[Item],
  state : State,
  emit : @rabbita.Emit[Event],
  label~ : String,
  heading~ : @html.Html,
  intro~ : @html.Html = @html.nothing,
  footer~ : @html.Html = @html.nothing,
  empty~ : @html.Html = @html.nothing,
  icon~ : (String) -> @html.Html,
  suggestions~ : Bool = false,
  sheet_labels? : (String, String),
  attrs~ : @html.Attrs = @html.Attrs::build(),
  class_~ : String = "",
  href~ : (Item) -> String? = _ => None,
  radio_group~ : (String, Array[String])? = None,
) -> @html.Html {
  let state = state.reconcile(items)
  fn panel(
    depth : Int32,
    entries : Array[Item],
    title : @html.Html,
  ) -> @html.Html {
    let panel_id = if depth == 0 { id } else { "\{id}-level-\{depth}" }
    let mut active = ""
    for index, item in entries {
      if !item.separator && item.id == state.active_id(depth) {
        active = "\{id}-item-\{depth}-\{index}"
      }
    }
    let mut parent_index = -1
    if depth > 0 {
      for index, item in state.items(items, depth - 1) {
        if item.id == state.expanded[depth - 1] {
          parent_index = index
        }
      }
    }
    let base = if depth == 0 {
      attrs
      .data_set("menu-component", id)
      .data_set("hover-lock", "")
      .data_set("menu-mode", if suggestions { "suggestions" } else { "menu" })
      .data_set("responsive-menu-sheet", (sheet_labels is Some(_)).to_string())
    } else {
      @html.Attrs::build()
      .data_set("menu-parent-item", "\{id}-item-\{depth - 1}-\{parent_index}")
      .style("position-anchor", "--\{id}-trigger-\{depth - 1}-\{parent_index}")
    }
    let base = base
      .id(panel_id)
      .data_set("menu-depth", depth.to_string())
      .data_set("navigation-depth", state.depth.to_string())
      .data_set("menu-current", (depth == state.depth).to_string())
      .role(if suggestions { "listbox" } else { "menu" })
      .tabindex(-1)
      .aria_label(
        if depth == 0 {
          label
        } else {
          state
          .items(items, depth - 1)
          .iter()
          .find_first(item => item.id == state.expanded[depth - 1])
          .map(item => item.label)
          .unwrap_or(label)
        },
      )
    let base = if active.is_empty() {
      base
    } else {
      base.aria_activedescendant(active)
    }
    let render_item = (index : Int32, item : Item) => {
      if item.separator {
        if !item.label.is_empty() {
          return @html.div(
            class="ui-menu-heading",
            attrs=@html.Attrs::build().aria_hidden("true"),
            item.label,
          )
        }
        return @html.div(
          class="ui-menu-separator",
          attrs=@html.Attrs::build().role("separator"),
          @html.nothing,
        )
      }
      let expanded = state.expanded.get(depth) == Some(item.id)
      let active = state.active_id(depth) == item.id
      let attrs = @html.Attrs::build()
        .id("\{id}-item-\{depth}-\{index}")
        .role(
          if suggestions {
            "option"
          } else if item.checked is Some(_) {
            if item.radio {
              "menuitemradio"
            } else {
              "menuitemcheckbox"
            }
          } else {
            "menuitem"
          },
        )
        .tabindex(-1)
        .aria_label(item.label)
        .aria_disabled(if item.disabled { "true" } else { "false" })
        .data_set("menu-item", item.id)
        .data_set("command-id", item.id)
        .data_set("active", active.to_string())
      let attrs = if item.default_action is Some(_) {
        attrs.data_set("menu-default", "")
      } else {
        attrs
      }
      let attrs = if suggestions {
        attrs.aria_selected(active.to_string())
      } else if item.checked is Some(checked) {
        attrs.aria_checked(checked.to_string())
      } else {
        attrs
      }
      let attrs = if item.children.is_empty() {
        attrs
      } else {
        attrs
        .aria_haspopup("menu")
        .aria_expanded(expanded.to_string())
        .aria_controls("\{id}-level-\{depth + 1}")
        .style("anchor-name", "--\{id}-trigger-\{depth}-\{index}")
      }
      let class = if active { "ui-menu-item active" } else { "ui-menu-item" }
      let content = [
        if item.icon.is_empty() {
          @html.nothing
        } else {
          @html.span(class="ui-menu-icon", icon(item.icon))
        },
        @html.span(class="ui-menu-copy", [
          @html.span(class="ui-menu-label", item.label),
          if item.detail.is_empty() {
            @html.nothing
          } else {
            @html.span(class="ui-menu-detail", item.detail)
          },
        ]),
        if item.checked is Some(_) {
          @html.span(
            class=if item.radio { "ui-menu-check" } else { "ui-menu-switch" },
            attrs=@html.Attrs::build().aria_hidden("true"),
            if item.radio && item.checked == Some(true) {
              icon("check")
            } else {
              @html.nothing
            },
          )
        } else if item.children.is_empty() {
          @html.nothing
        } else {
          @html.span(class="ui-menu-chevron", icon("right"))
        },
      ]
      if !suggestions &&
        !item.disabled &&
        item.checked is None &&
        item.children.is_empty() &&
        href(item) is Some(url) {
        @html.a(class~, href=url, attrs~, content)
      } else {
        @html.button(
          class~,
          disabled=item.disabled,
          attrs~,
          on_click=emit(Click(depth, item.id)),
          content,
        )
      }
    }
    let item_views = entries.mapi(render_item)
    let item_views = if depth == 0 &&
      radio_group is Some((label, ids)) &&
      entries.search_by(item => ids.contains(item.id)) is Some(first) &&
      first + ids.length() <= entries.length() &&
      entries[first:first + ids.length()].map(item => item.id) == ids &&
      entries[first:first + ids.length()]
      .iter()
      .all(item => item.radio && item.checked is Some(_)) {
      [
        ..item_views[:first],
        @html.div(
          class="ui-menu-radio-group",
          attrs=@html.Attrs::build().role("group").aria_label(label),
          item_views[first:first + ids.length()].to_owned(),
        ),
        ..item_views[first + ids.length():],
      ]
    } else {
      item_views
    }
    @overlay.panel(
      class_=if depth == 0 { "ui-menu " + class_ } else { "ui-menu ui-submenu" },
      attrs=base,
      children=[
        @html.div(
          class=if sheet_labels is Some(_) {
            "ui-menu-heading ui-bottom-sheet-header"
          } else {
            "ui-menu-heading"
          },
          [
            if sheet_labels is Some((back, _)) && depth > 0 {
              @html.button(
                type_="button",
                class="ui-menu-sheet-button ui-bottom-sheet-dismiss",
                attrs=@html.Attrs::build().aria_label(back),
                on_click=emit(Parent),
                icon("left"),
              )
            } else {
              @html.nothing
            },
            title,
            if sheet_labels is Some((_, close)) {
              @html.button(
                type_="button",
                class="ui-menu-sheet-button ui-menu-sheet-close ui-bottom-sheet-dismiss",
                attrs=@html.Attrs::build().aria_label(close),
                on_click=emit(Dismiss(true)),
                icon("close"),
              )
            } else {
              @html.nothing
            },
          ],
        ),
        if depth == 0 {
          intro
        } else {
          @html.nothing
        },
        if entries.is_empty() {
          empty
        } else {
          @html.nothing
        },
        @html.div(class="ui-menu-items", item_views),
        if depth == 0 {
          footer
        } else {
          @html.nothing
        },
        if state.expanded.get(depth) is Some(parent) {
          match
            entries
            .iter()
            .find_first(item => item.id == parent && !item.disabled) {
            Some(item) =>
              panel(depth + 1, item.children, @html.text(item.label))
            None => @html.nothing
          }
        } else {
          @html.nothing
        },
      ],
    )
  }
  panel(0, items, heading)
}
