///|
/// Adapt editor capabilities to the shared menu; all interaction lives there.
fn command_menu(
  id : String,
  state : Chrome,
  language : String,
  snapshot : @core.Snapshot,
  emit : @rabbita.Emit[ChromeMsg],
  images : Bool,
  mentions : Bool,
  folded : Set[String],
  tips : @html.Html,
) -> @html.Html {
  let block = match state.surface {
    BlockMenu(block) | SelectionMenu(block) => block
    _ => ""
  }
  let type_ = match snapshot.document.block(block) {
    Some(Quote(_, _)) => Some("quote")
    Some(Table(_, _)) => Some("table")
    Some(Text(_, _, _)) =>
      Some(block_type(snapshot, snapshot.document.block_leaves(block)[0]))
    None => None
  }
  let slash_label = if state.surface is Slash(_, _, start, _) &&
    start != active_leaf(snapshot).start {
    "editor.inlineElements"
  } else {
    "editor.insertElements"
  }
  @menu.view(
    "\{id}-commands",
    command_tree(state, language, snapshot, images~, mentions~, folded~),
    state.menu,
    emit.map(event => Menu(event)),
    sheet_labels=(
      @i18n.text(language, "navigation.back"),
      @i18n.text(language, "editor.close"),
    ),
    class_="editor-floating editor-command-menu",
    attrs=panel_attrs("menu")
      .data_set("anchor-block", block)
      .data_set("menu-target", block)
      .data_set(
        "retain-table-axes",
        @json.to_json(
          block_table_owner(snapshot, block).map(table => [table]).unwrap_or([]),
        ).stringify(),
      )
      .data_set(
        "menu-anchor",
        if block.is_empty() {
          "selection"
        } else {
          "trigger"
        },
      )
      .data_set(
        "menu-focus",
        if state.menu_pointer {
          "pointer"
        } else {
          "keyboard"
        },
      )
      .data_set("command-menu", ""),
    suggestions=state.surface is Slash(_, _, _, _),
    label=@i18n.text(
      language,
      if block.is_empty() {
        slash_label
      } else {
        "editor.blockActions"
      },
    ),
    heading=@html.fragment([
      if type_ is Some(type_) {
        glyph(type_)
      } else {
        @html.nothing
      },
      @html.text(
        if type_ is Some(type_) {
          @i18n.text(language, block_type_label(type_))
        } else {
          @i18n.text(language, slash_label)
        },
      ),
    ]),
    intro=tips,
    footer=@html.div(
      class="ui-menu-footer",
      @i18n.text(
        language,
        if block.is_empty() {
          "editor.menuKeys"
        } else {
          "editor.blockMenuKeys"
        },
      ),
    ),
    empty=@html.p(
      class="ui-menu-empty",
      @i18n.text(language, "editor.noResults"),
    ),
    icon=glyph,
  )
}
