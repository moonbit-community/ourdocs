///|
let emoji_categories : Array[String] = [
  "editor.emojiPeople", "editor.emojiAnimals", "editor.emojiFood", "editor.emojiActivity",
  "editor.emojiPlaces", "editor.emojiObjects", "editor.emojiSymbols", "editor.emojiFlags",
]

///|
fn emoji_picker(
  query : String,
  category : Int32,
  language : String,
  emit : @rabbita.Emit[ChromeMsg],
  inline_at~ : Int32? = None,
) -> @html.Html {
  let title = @i18n.text(language, "editor.insertEmoji")
  let search = @i18n.text(language, "editor.searchEmoji")
  let needle = query.trim().to_owned().to_lower().replace_all(old="_", new=" ")
  let entries = if needle.is_empty() {
    emoji_catalog[category]
  } else {
    let exact = []
    let related = []
    for group in emoji_catalog {
      for entry in group {
        let (value, english, chinese, keywords) = entry
        let english = english.to_lower()
        if english == needle || chinese == needle || value == needle {
          exact.push(entry)
        } else if english.contains(needle) ||
          chinese.contains(needle) ||
          keywords.to_lower().contains(needle) ||
          value.contains(needle) {
          related.push(entry)
        }
      }
    }
    exact.append(related)
    exact
  }
  let first = entries.get(0).map(entry => entry.0)
  let submit = first
    .map(value => emit(Action("choose-emoji:" + value)))
    .unwrap_or(@rabbita.none)
  let heading = @i18n.text(
    language,
    if needle.is_empty() {
      emoji_categories[category]
    } else {
      "editor.emojiResults"
    },
  )
  let attrs = panel_attrs("link")
    .role("dialog")
    .aria_label(title)
    .data_set("hover-lock", "")
  let attrs = match inline_at {
    Some(offset) =>
      attrs
      .data_set("emoji-picker", "inline")
      .data_set("emoji-anchor", offset.to_string())
    None => attrs.data_set("emoji-picker", "search")
  }
  @overlay.panel(
    class_="editor-floating editor-link-popover editor-emoji-picker",
    attrs~,
    children=[
      @html.form(on_submit=submit, [
        if inline_at is None {
          @text_field.view(
            query,
            emit.map(value => InlineText(value)),
            size=@text_field.Compact,
            placeholder=search,
            class_="editor-emoji-search",
            attrs=@html.Attrs::build()
              .aria_label(search)
              .data_set("inline-focus", "true"),
          )
        } else {
          @html.nothing
        },
        @html.div(
          class="editor-emoji-results",
          attrs=@html.Attrs::build().data_set(
            "emoji-results",
            if needle.is_empty() {
              category.to_string()
            } else {
              needle
            },
          ),
          [
            @html.p(class="editor-emoji-group", heading),
            if first is None {
              @html.p(
                class="editor-emoji-empty",
                attrs=@html.Attrs::build().role("status"),
                @i18n.text(language, "editor.noEmoji"),
              )
            } else {
              @html.div(
                class="editor-emoji-options",
                attrs=@html.Attrs::build().role("toolbar").aria_label(heading),
                entries.mapi((index, entry) => {
                  let (value, english, chinese, _) = entry
                  let label = if language == "zh" && !chinese.is_empty() {
                    chinese
                  } else {
                    english
                  }
                  @html.button(
                    type_=if index == 0 { "submit" } else { "button" },
                    class="editor-tool",
                    on_click=if index == 0 {
                      @rabbita.none
                    } else {
                      emit(Action("choose-emoji:" + value))
                    },
                    attrs=@html.Attrs::build()
                      .aria_label(label)
                      .data_set("tooltip", label)
                      .data_set("emoji-value", value)
                      .tabindex(if index == 0 { 0 } else { -1 }),
                    value,
                  )
                }),
              )
            },
          ],
        ),
        if needle.is_empty() {
          @html.div(
            class="editor-emoji-categories",
            attrs=@html.Attrs::build()
              .role("group")
              .aria_label(@i18n.text(language, "editor.emojiCategories")),
            emoji_categories.mapi((index, key) => {
              @html.button(
                class="editor-emoji-category",
                type_="button",
                on_click=emit(EmojiCategory(index)),
                attrs=@html.Attrs::build().aria_pressed(
                  (index == category).to_string(),
                ),
                @i18n.text(language, key),
              )
            }),
          )
        } else {
          @html.nothing
        },
      ]),
    ],
  )
}
