///|
#derive(Eq)
priv struct GridControls {
  table : String
  target : String
  axis : String
  selection : @core.GridSelection
  popup : String
  colors : Bool
  last_color : ColorChoice
  menu : @menu.State
  clipboard : @core.Fragment?
  clipboard_busy : Bool
  clipboard_error : Bool
}

///|
fn grid_coverage(
  state : GridControls,
  snapshot : @core.Snapshot,
) -> GridControls {
  guard snapshot.document.table(state.table) is Some(table) else {
    return state
  }
  let mode = table.selection_mode(state.selection)
  {
    ..state,
    axis: match mode {
      WholeTable => "table"
      Columns => "column"
      Rows => "row"
      Cells => "cells"
    },
    target: match mode {
      WholeTable => state.table
      Columns => state.selection.anchor_column
      Rows => state.selection.anchor_row
      Cells => state.target
    },
  }
}

///|
priv enum GridMsg {
  Pointer(String)
  Menu(@menu.Event)
  Action(String)
  ClipboardRead(String, String, @core.GridSelection, @browser.ClipboardContent?)
  ClipboardDone(Bool, @core.Fragment?)
}

///|
#derive(FromJson)
priv struct GridEvent {
  kind : String
  table : String
  target : String
  axis : String
  width : Int32
  after : Bool
  anchor_row : String
  anchor_column : String
  focus_row : String
  focus_column : String
}

///|
priv suberror TableBinding {
  TableBinding(
    String,
    @rabbita.Emit[GridMsg],
    (String, FixedArray[@browser.ImageFile], (@rabbita.Cmd) -> Unit) -> String,
  )
}

///|
#external
priv type TableBridge

///|
fn load_tables(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  guard payload is TableBinding(id, emit, clipboard) else { return None }
  let mut tagger = emit
  let bridge = attach_tables(
    id,
    create_drag_feedback,
    @menu.trigger_hover_allowed,
    overlay_viewport(),
    @menu.sync,
    @modal.sync_popup_sheet,
    (raw, files) => clipboard(raw, files, command => scheduler.add(command)),
    @browser.copy_clipboard_event,
    @browser.clipboard_event_fragment,
    @browser.clipboard_event_files,
    raw => scheduler.add(tagger(Pointer(raw))),
  )
  Some({
    unload: _ => detach_tables(bridge),
    update_tagger: payload => {
      if payload is TableBinding(_, next, _) {
        tagger = next
      }
    },
  })
}

///|
fn grid_items(
  state : GridControls,
  snapshot : @core.Snapshot,
  language : String,
) -> Array[@menu.Item] {
  guard snapshot.document.table(state.table) is Some(table) else { return [] }
  if state.popup == "alignment" {
    let (rows, columns) = table.selection_cells(state.selection)
    let horizontal = table.selection_alignment(state.table, rows, columns)
    let vertical = table.selection_vertical_alignment(
      state.table,
      rows,
      columns,
    )
    return [
      @menu.Item::new(
        "align-left",
        @i18n.text(language, "editor.alignLeft"),
        icon="align-left",
        checked=Some(horizontal == Some(Left)),
        radio=true,
      ),
      @menu.Item::new(
        "align-center",
        @i18n.text(language, "editor.alignCenter"),
        icon="align-center",
        checked=Some(horizontal == Some(Center)),
        radio=true,
      ),
      @menu.Item::new(
        "align-right",
        @i18n.text(language, "editor.alignRight"),
        icon="align-right",
        checked=Some(horizontal == Some(Right)),
        radio=true,
      ),
      @menu.Item::separator(),
      @menu.Item::new(
        "vertical-top",
        @i18n.text(language, "editor.alignTop"),
        icon="align-top",
        checked=Some(vertical == Some(Top)),
        radio=true,
      ),
      @menu.Item::new(
        "vertical-middle",
        @i18n.text(language, "editor.alignMiddle"),
        icon="align-middle",
        checked=Some(vertical == Some(Middle)),
        radio=true,
      ),
      @menu.Item::new(
        "vertical-bottom",
        @i18n.text(language, "editor.alignBottom"),
        icon="align-bottom",
        checked=Some(vertical == Some(Bottom)),
        radio=true,
      ),
    ]
  }
  let clear = @menu.Item::new(
    "clear",
    @i18n.text(language, "editor.tableClearCells"),
    icon="paragraph",
  )
  if state.axis == "table" {
    return [
      @menu.Item::new(
        "table-header-row",
        @i18n.text(language, "editor.tableHeaderRow"),
        icon="table-header-row",
        checked=Some(table.header_row),
      ),
      @menu.Item::new(
        "table-header-column",
        @i18n.text(language, "editor.tableHeaderColumn"),
        icon="table-header-column",
        checked=Some(table.header_column),
      ),
      @menu.Item::new(
        "table-alignment",
        @i18n.text(language, "editor.tableAlignment"),
        icon="align-left",
        children=block_alignment_choices(
          language,
          "table",
          table.alignment is Center,
        ),
      ),
      @menu.Item::new(
        "table-reset-row-heights",
        @i18n.text(language, "editor.tableResetAllRowHeights"),
        icon="align-middle",
      ),
      @menu.Item::separator(),
      clear,
    ]
  }
  let column = state.axis == "column"
  if state.axis == "cells" {
    return [clear]
  }
  [
    @menu.Item::new(
      "before",
      @i18n.text(
        language,
        if column {
          "editor.tableInsertColumnBefore"
        } else {
          "editor.tableInsertRowBefore"
        },
      ),
      icon=if column { "left" } else { "up" },
      disabled=if column {
        table.columns.length() >= 32
      } else {
        table.rows.length() >= 200
      },
    ),
    @menu.Item::new(
      "after",
      @i18n.text(
        language,
        if column {
          "editor.tableInsertColumnAfter"
        } else {
          "editor.tableInsertRowAfter"
        },
      ),
      icon=if column { "right" } else { "down" },
      disabled=if column {
        table.columns.length() >= 32
      } else {
        table.rows.length() >= 200
      },
    ),
    clear,
    @menu.Item::new(
      "reset-size",
      @i18n.text(
        language,
        if column {
          "editor.tableResetColumnWidth"
        } else {
          "editor.tableResetRowHeight"
        },
      ),
      icon=if column { "fill-width" } else { "align-middle" },
    ),
  ]
}

///|
fn grid_action(
  editor : @browser.Editor,
  state : GridControls,
  action : String,
) -> @rabbita.Cmd {
  let doc = (editor.read)().document
  guard doc.table(state.table) is Some(table) else { return @rabbita.none }
  let column = state.axis == "column"
  let (rows, columns) = table.selection_cells(state.selection)
  if state.axis == "table" &&
    table_setting_commands(table, state.table, action) is Some(commands) {
    return editor.commands(commands)
  }
  if action == "reset-size" {
    return editor.commands(
      (if column { columns } else { rows }).map(target => {
        TableAction(
          state.table,
          if column {
            ResizeColumn(target, @core.default_table_column_width)
          } else {
            SetRowHeight(target, None)
          },
        )
      }),
    )
  }
  if action == "merge" || action == "split" {
    return editor.command(
      TableAction(
        state.table,
        if action == "merge" {
          MergeCells(rows, columns)
        } else {
          SplitCells(rows, columns)
        },
      ),
    )
  }
  if action == "clear" {
    return editor.command(ClearTableCells(state.table, rows, columns))
  }
  if action == "apply-color" {
    let mark = match state.last_color {
      Text(color) => @core.Mark::Foreground(color)
      Highlight(color) => Background(color)
    }
    let runs = table.selected_runs(state.table, rows, columns)
    let active = !runs.is_empty() &&
      runs.all(run => {
        mark_color(run.marks, state.last_color.is_background()) is Some(_)
      })
    return editor.command(
      FormatTableCells(state.table, rows, columns, mark, !active),
    )
  }
  if action == "reset-colors" {
    return editor.commands([
      FormatTableCells(state.table, rows, columns, Foreground(Gray), false),
      FormatTableCells(state.table, rows, columns, Background(LightGray), false),
    ])
  }
  if action.has_prefix("format:") ||
    action.has_prefix("foreground:") ||
    action.has_prefix("background:") {
    let mark : @core.Mark? = if action.has_prefix("format:") {
      match action {
        "format:bold" => Some(Bold)
        "format:italic" => Some(Italic)
        "format:underline" => Some(Underline)
        "format:strikethrough" => Some(Strikethrough)
        "format:code" => Some(Code)
        _ => None
      }
    } else if action.has_prefix("foreground:") {
      Some(
        Foreground(
          @core.TextColor::from_key(action[11:].to_owned()).unwrap_or(Gray),
        ),
      )
    } else {
      Some(
        Background(
          @core.BackgroundColor::from_key(action[11:].to_owned()).unwrap_or(
            LightGray,
          ),
        ),
      )
    }
    guard mark is Some(mark) else { return @rabbita.none }
    let runs = table.selected_runs(state.table, rows, columns)
    let enabled = if action.has_suffix(":default") {
      false
    } else if action.has_prefix("format:") {
      !(!runs.is_empty() && runs.all(run => run.marks.contains(mark)))
    } else {
      true
    }
    return editor.command(
      FormatTableCells(state.table, rows, columns, mark, enabled),
    )
  }
  if action == "delete" {
    if state.axis == "table" {
      return editor.command(DeleteBlock(state.table))
    }
    if state.axis == "cells" {
      return editor.command(ClearTableCells(state.table, rows, columns))
    }
    return editor.commands(
      (if column { columns } else { rows }).map(target => {
        TableAction(
          state.table,
          if column {
            DeleteColumn(target)
          } else {
            DeleteRow(target)
          },
        )
      }),
    )
  }
  let edit : @core.TableEdit = if action.has_prefix("vertical-") {
    SetCellsVerticalAlignment(
      rows,
      columns,
      match action {
        "vertical-middle" => Middle
        "vertical-bottom" => Bottom
        _ => Top
      },
    )
  } else if action.has_prefix("align-") {
    SetCellsAlignment(
      rows,
      columns,
      match action {
        "align-center" => Center
        "align-right" => Right
        _ => Left
      },
    )
  } else if action == "fill" {
    SetFillColumn(
      if table.fill_column == Some(state.target) {
        None
      } else {
        Some(state.target)
      },
    )
  } else if action == "delete" {
    if column {
      DeleteColumn(state.target)
    } else {
      DeleteRow(state.target)
    }
  } else {
    let fresh = next_grid_identity()
    if column {
      InsertColumn(
        (if action == "after" { columns.last() } else { columns.get(0) }).unwrap_or(
          state.target,
        ),
        { id: fresh, width: @core.default_table_column_width, },
        action == "after",
      )
    } else {
      InsertRow(
        (if action == "after" { rows.last() } else { rows.get(0) }).unwrap_or(
          state.target,
        ),
        fresh,
        action == "after",
      )
    }
  }
  editor.command(TableAction(state.table, edit))
}

///|
fn table_controls(
  editor : @browser.Editor,
  language : @rabbita.Val[String],
) -> @rabbita.Val[@html.Html] {
  let id = editor.id + "-table-commands"
  let empty : GridControls = {
    table: "",
    target: "",
    axis: "",
    selection: {
      mode: Cells,
      anchor_row: "",
      anchor_column: "",
      focus_row: "",
      focus_column: "",
    },
    popup: "",
    colors: false,
    last_color: Highlight(default_highlight_color),
    menu: @menu.State::new(),
    clipboard: None,
    clipboard_busy: false,
    clipboard_error: false,
  }
  let (state, emit) = @rabbita.create_state_with_input(
    input=language,
    init=(_, _) => (empty, @rabbita.none),
    update=(state, language, msg, emit) => {
      let empty = {
        ..empty,
        last_color: state.last_color,
        clipboard: state.clipboard,
      }
      let snapshot = (editor.read)()
      let state = grid_coverage(state, snapshot)
      let refresh = @cmd.custom_cmd(
        _ => {
          paint_grid(
            editor.id,
            state.table,
            state.target,
            state.axis,
            state.selection,
          )
          @menu.sync(id)
        },
        kind=@cmd.after_render,
      )
      match msg {
        GridMsg::ClipboardDone(ok, fragment) =>
          (
            {
              ..state,
              clipboard_busy: false,
              clipboard_error: !ok,
              clipboard: if ok {
                fragment
              } else {
                state.clipboard
              },
            },
            @rabbita.batch([
              refresh,
              @copy.feedback(ok, @i18n.text(language, "clipboard.copied")),
            ]),
          )
        ClipboardRead(action, table_id, selection, content) => {
          let fragment = content.map(content => content.fragment)
          if action == "probe" {
            return ({ ..state, clipboard: fragment, }, refresh)
          }
          let valid = snapshot.document
            .table(table_id)
            .bind(table => {
              let (rows, columns) = table.selection_cells(selection)
              fragment.filter(fragment => {
                table.accepts_fragment(rows, columns, fragment)
              })
            })
          guard valid is Some(fragment) &&
            content is Some(content) &&
            state.table == table_id &&
            state.selection == selection else {
            return (
              {
                ..state,
                clipboard_busy: false,
                clipboard_error: true,
                clipboard: fragment,
              },
              refresh,
            )
          }
          let table = snapshot.document.table(table_id).unwrap()
          let (rows, columns) = table.selection_cells(selection)
          return (
            {
              ..state,
              clipboard_busy: false,
              clipboard_error: false,
              clipboard: Some(fragment),
            },
            @rabbita.batch([
              (editor.paste_grid_content)(table_id, rows, columns, content),
              editor.focus,
              refresh,
            ]),
          )
        }
        GridMsg::Action(action) => {
          if action == "copy" || action == "paste" {
            guard !state.clipboard_busy &&
              snapshot.document.table(state.table) is Some(table) else {
              return (state, @rabbita.none)
            }
            let (rows, columns) = table.selection_cells(state.selection)
            if action == "copy" {
              guard table.fragment(state.table, rows, columns) is Some(fragment) else {
                return ({ ..state, clipboard_error: true, }, refresh)
              }
              return (
                { ..state, clipboard_busy: true, clipboard_error: false, },
                (editor.copy_grid_fragment)(
                  fragment,
                  emit.map(ok => GridMsg::ClipboardDone(ok, Some(fragment))),
                ),
              )
            }
            return (
              { ..state, clipboard_busy: true, clipboard_error: false, },
              @browser.read_clipboard_content(
                emit.map(content => {
                  ClipboardRead("paste", state.table, state.selection, content)
                }),
                rich_images=editor.images_enabled,
              ),
            )
          }
          if action == "more" || action == "alignment" {
            return (
              {
                ..state,
                popup: if state.popup == action {
                  ""
                } else {
                  action
                },
                colors: false,
                menu: @menu.update(
                  grid_items({ ..state, popup: action, }, snapshot, language),
                  @menu.State::new(),
                  First,
                ).state,
              },
              refresh,
            )
          }
          if action == "colors" {
            return ({ ..state, colors: !state.colors, popup: "", }, refresh)
          }
          let choice = if action.has_prefix("foreground:") {
            @core.TextColor::from_key(action[11:].to_owned()).map(color => {
              ColorChoice::Text(color)
            })
          } else if action.has_prefix("background:") {
            @core.BackgroundColor::from_key(action[11:].to_owned()).map(color => {
              ColorChoice::Highlight(color)
            })
          } else {
            None
          }
          let next = if action == "delete" {
            { ..empty, last_color: state.last_color, }
          } else {
            {
              ..state,
              popup: "",
              colors: false,
              last_color: choice.unwrap_or(state.last_color),
            }
          }
          (
            next,
            @rabbita.batch([
              grid_action(editor, state, action),
              @cmd.custom_cmd(
                _ => {
                  paint_grid(
                    editor.id,
                    next.table,
                    next.target,
                    next.axis,
                    next.selection,
                  )
                  @menu.sync(id)
                },
                kind=@cmd.after_render,
              ),
            ]),
          )
        }
        Pointer(raw) => {
          let event : GridEvent = @json.from_json(@json.parse(raw)) catch {
            _ => return (state, @rabbita.none)
          }
          if event.kind == "clipboard-changed" {
            let raw = @browser.cached_clipboard()
            let fragment : @core.Fragment? = Some(
              @json.from_json(@json.parse(raw)),
            ) catch {
              _ => None
            }
            return (
              {
                ..state,
                clipboard: fragment.filter(fragment => fragment.validate()),
              },
              refresh,
            )
          }
          if event.kind == "copy" ||
            event.kind == "paste" ||
            event.kind == "delete" {
            return (state, emit(Action(event.kind)))
          }
          if event.kind == "clipboard-applied" ||
            event.kind == "clipboard-rejected" {
            return (
              { ..state, clipboard_error: event.kind == "clipboard-rejected", },
              refresh,
            )
          }
          if event.kind == "outside" || event.kind == "escape" {
            return (
              empty,
              @cmd.custom_cmd(
                _ => paint_grid(editor.id, "", "", "", empty.selection),
                kind=@cmd.after_render,
              ),
            )
          }
          if event.kind == "move" {
            let table = snapshot.document.table(event.table).unwrap()
            let (rows, columns) = table.selection_cells(state.selection)
            let sources = if event.axis == "column" { columns } else { rows }
            let command = editor.command(
              TableAction(
                event.table,
                if event.axis == "column" {
                  MoveColumns(sources, event.target, event.after)
                } else {
                  MoveRows(sources, event.target, event.after)
                },
              ),
            )
            return (state, @rabbita.batch([command, refresh]))
          }
          if event.kind == "insert-before" || event.kind == "insert-after" {
            let target = {
              ..empty,
              table: event.table,
              target: event.target,
              axis: event.axis,
            }
            return (
              empty,
              @rabbita.batch([
                grid_action(
                  editor,
                  target,
                  if event.kind == "insert-before" {
                    "before"
                  } else {
                    "after"
                  },
                ),
                @cmd.custom_cmd(
                  _ => paint_grid(editor.id, "", "", "", empty.selection),
                  kind=@cmd.after_render,
                ),
              ]),
            )
          }
          if event.kind == "resize" ||
            event.kind == "reset-size" ||
            event.kind == "reset-fill" {
            let commands : Array[@core.Command] = [
              TableAction(
                event.table,
                if event.axis == "row" {
                  SetRowHeight(
                    event.target,
                    if event.kind == "reset-size" {
                      None
                    } else {
                      Some(event.width)
                    },
                  )
                } else {
                  ResizeColumn(
                    event.target,
                    if event.kind == "resize" {
                      event.width
                    } else {
                      @core.default_table_column_width
                    },
                  )
                },
              ),
            ]
            if event.kind == "reset-fill" {
              commands.push(
                TableAction(event.table, SetFillColumn(Some(event.target))),
              )
            }
            return (
              empty,
              @rabbita.batch([
                editor.commands(commands),
                @cmd.custom_cmd(
                  _ => paint_grid(editor.id, "", "", "", empty.selection),
                  kind=@cmd.after_render,
                ),
              ]),
            )
          }
          if event.kind == "fill" {
            guard snapshot.document.table(event.table) is Some(table) else {
              return (state, @rabbita.none)
            }
            let selection : @core.GridSelection = {
              mode: Cells,
              anchor_row: event.anchor_row,
              anchor_column: event.anchor_column,
              focus_row: event.focus_row,
              focus_column: event.focus_column,
            }
            let (rows, columns) = table.selection_cells(selection)
            let next = grid_coverage(
              {
                ..state,
                table: event.table,
                axis: "cells",
                selection,
                popup: "",
                colors: false,
              },
              snapshot,
            )
            return (
              next,
              @rabbita.batch([
                editor.command(
                  FillTableCells(
                    event.table,
                    event.anchor_row,
                    event.anchor_column,
                    rows,
                    columns,
                  ),
                ),
                @cmd.custom_cmd(
                  _ => {
                    paint_grid(
                      editor.id,
                      event.table,
                      next.target,
                      next.axis,
                      selection,
                    )
                  },
                  kind=@cmd.after_render,
                ),
              ]),
            )
          }
          if event.kind == "clear" ||
            event.kind == "copy" ||
            event.kind.has_prefix("format:") {
            return (state, grid_action(editor, state, event.kind))
          }
          let next = {
            table: event.table,
            target: event.target,
            axis: event.axis,
            selection: {
              mode: match event.axis {
                "row" => Rows
                "column" => Columns
                "table" => WholeTable
                _ => Cells
              },
              anchor_row: event.anchor_row,
              anchor_column: event.anchor_column,
              focus_row: event.focus_row,
              focus_column: event.focus_column,
            },
            popup: "",
            colors: false,
            last_color: state.last_color,
            menu: @menu.State::new(),
            clipboard: state.clipboard,
            clipboard_busy: false,
            clipboard_error: false,
          }
          let next = {
            ..next,
            menu: @menu.update(
              grid_items(next, snapshot, language),
              next.menu,
              First,
            ).state,
          }
          let next = grid_coverage(next, snapshot)
          (
            next,
            @rabbita.batch([
              @browser.read_clipboard_fragment(
                emit.map(fragment => {
                  ClipboardRead(
                    "probe",
                    next.table,
                    next.selection,
                    fragment.map(fragment => { fragment, images: None, }),
                  )
                }),
              ),
              @cmd.custom_cmd(
                _ => {
                  paint_grid(
                    editor.id,
                    next.table,
                    next.target,
                    next.axis,
                    next.selection,
                  )
                  @menu.sync(id)
                },
                kind=@cmd.after_render,
              ),
            ]),
          )
        }
        Menu(event) => {
          if event is Open(_, _) || event is Preview(_) {
            let target = match event {
              Open(target, _) | Preview(target) => target
              _ => ""
            }
            let next = { ..state, popup: target, colors: false, }
            return (
              {
                ..next,
                menu: @menu.update(
                  grid_items(next, snapshot, language),
                  @menu.State::new(),
                  if event is Open(_, true) {
                    Last
                  } else {
                    First
                  },
                ).state,
              },
              refresh,
            )
          }
          let result = @menu.update(
            grid_items(state, snapshot, language),
            state.menu,
            event,
          )
          match result.effect {
            Run(action) => {
              let next = if action == "delete" {
                empty
              } else {
                { ..state, popup: "", menu: result.state, }
              }
              (
                next,
                @rabbita.batch([
                  grid_action(editor, state, action),
                  @cmd.custom_cmd(
                    _ => {
                      paint_grid(
                        editor.id,
                        next.table,
                        next.target,
                        next.axis,
                        next.selection,
                      )
                      @menu.sync(id)
                    },
                    kind=@cmd.after_render,
                  ),
                ]),
              )
            }
            Close(_) => ({ ..state, popup: "", }, refresh)
            _ => ({ ..state, menu: result.state, }, refresh)
          }
        }
      }
    },
    subscriptions=(_, _, emit) => {
      @sub.batch([
        @sub.custom_sub(
          "table:" + editor.id,
          Local,
          TableBinding(editor.id, emit, editor.grid_clipboard),
          @sub.SubLoader(load_tables),
        ),
        @menu.subscription(id, editor.id, emit.map(event => Menu(event)), suspended=() => {
          is_composing(editor.id)
        }),
      ])
    },
  )
  state.view3(language, editor.state, (state, language, view) => {
    let state = grid_coverage(state, view.snapshot)
    if state.table.is_empty() ||
      view.read_only ||
      view.composing ||
      view.snapshot.document.table(state.table) is None {
      return @html.nothing
    }
    @html.div(
      attrs=@html.Attrs::build()
        .data_set("table-selection", editor.id)
        .data_set(
          "selection-source",
          match state.selection.mode {
            WholeTable => "table"
            Columns => "column"
            Rows => "row"
            Cells => "cells"
          },
        )
        .data_set("retain-table-axes", @json.to_json([state.table]).stringify())
        .data_set("hover-lock", ""),
      [
        grid_fill_handle(state, view.snapshot, language),
        grid_toolbar(editor.id, id, state, view.snapshot, language, emit),
        if state.colors {
          grid_colors(state, view.snapshot, language, emit)
        } else {
          @html.nothing
        },
        if !state.popup.is_empty() {
          @menu.view(
            id,
            grid_items(state, view.snapshot, language),
            state.menu,
            emit.map(event => Menu(event)),
            sheet_labels=(
              @i18n.text(language, "navigation.back"),
              @i18n.text(language, "editor.close"),
            ),
            class_="editor-floating editor-command-menu",
            attrs=@html.Attrs::build()
              .data_set("menu-anchor", "trigger")
              .data_set("menu-target", state.popup)
              .data_set("menu-focus", "keyboard"),
            label=@i18n.text(
              language,
              if state.axis == "table" {
                "editor.table"
              } else if state.axis == "column" {
                "editor.tableColumn"
              } else {
                "editor.tableRow"
              },
            ),
            heading=@html.text(
              @i18n.text(
                language,
                if state.popup == "alignment" {
                  "editor.tableCellAlignment"
                } else if state.axis == "table" {
                  "editor.table"
                } else if state.axis == "cells" {
                  "editor.tableCells"
                } else if state.axis == "column" {
                  "editor.tableColumn"
                } else {
                  "editor.tableRow"
                },
              ),
            ),
            footer=@html.div(
              class="ui-menu-footer",
              @i18n.text(language, "editor.tableMenuKeys"),
            ),
            icon=glyph,
          )
        } else {
          @html.nothing
        },
      ],
    )
  })
}

///|
extern "js" fn next_grid_identity() -> String =
  #|()=>crypto.randomUUID()

///|
extern "js" fn paint_grid(
  id : String,
  table : String,
  target : String,
  axis : String,
  selection : @core.GridSelection,
) -> Unit =
  #|(id,table,target,axis,selection)=>{
  #| const owner=document.getElementById(id);if(!owner)return;
  #| owner.dataset.gridTable=table;owner.dataset.gridTarget=target;owner.dataset.gridAxis=axis;owner.dataset.gridGesture=document.querySelector(`[data-table-selection="${id}"]`)?.dataset.selectionSource||'';owner.dataset.gridAnchorRow=selection.anchor_row;owner.dataset.gridAnchorColumn=selection.anchor_column;owner.dataset.gridFocusRow=selection.focus_row;owner.dataset.gridFocusColumn=selection.focus_column;
  #| document[Symbol.for('ourdocs.table-chrome.v1')]?.get(id)?.paint();
  #|}

///|
extern "js" fn attach_tables(
  id : String,
  feedback : (String, String, String) -> DragFeedback,
  hover_allowed : () -> Bool,
  overlay_viewport : OverlayViewport,
  sync_menu : (String) -> Unit,
  sync_popup_sheet : (@modal.PopupSheetElement, String, Bool) -> Unit,
  clipboard : (String, FixedArray[@browser.ImageFile]) -> String,
  copy_clipboard : (@browser.ClipboardEvent, String) -> Bool,
  clipboard_fragment : (@browser.ClipboardEvent) -> String,
  clipboard_files : (@browser.ClipboardEvent) -> FixedArray[@browser.ImageFile],
  callback : (String) -> Unit,
) -> TableBridge =
  #|(id,feedback,hoverAllowed,overlayViewport,syncMenu,syncPopupSheet,clipboard,copyClipboard,clipboardFragment,clipboardFiles,callback)=>{
  #| const abort=new AbortController(),options={signal:abort.signal},owner=()=>document.getElementById(id);
  #| const composition=()=>document.querySelector(`[data-editor-ui="${id}"]`);
  #| const chrome=()=>composition()?.querySelector(':scope > [data-table-selection]');
  #| const emit=(kind,values={})=>callback(JSON.stringify({kind,table:'',target:'',axis:'',width:0,source:'',after:false,anchor_row:'',anchor_column:'',focus_row:'',focus_column:'',...values}));
  #| const registry=document[Symbol.for('ourdocs.table-chrome.v1')] ||= new Map();
  #| document.addEventListener('ourdocs-block-drop',event=>{if(event.detail.owner===id&&chrome())emit('outside');},options);
  #| const gridRequest=(kind,data={},files=[])=>{const root=owner();if(!chrome()||!root?.dataset.gridTable)return null;return clipboard(JSON.stringify({kind,table:root.dataset.gridTable,selection:{mode:root.dataset.gridAxis==='table'?'WholeTable':root.dataset.gridAxis==='column'?'Columns':root.dataset.gridAxis==='row'?'Rows':'Cells',anchor_row:root.dataset.gridAnchorRow,anchor_column:root.dataset.gridAnchorColumn,focus_row:root.dataset.gridFocusRow,focus_column:root.dataset.gridFocusColumn},internal:'',html:'',...data}),files);};
  #| const remember=internal=>{document[Symbol.for('ourdocs.clipboard.fragment.v1')]=internal;document.dispatchEvent(new Event('ourdocs-clipboard-change'));};
  #| document.addEventListener('ourdocs-clipboard-change',()=>emit('clipboard-changed'),options);
  #| document.addEventListener('copy',event=>{
  #|   if(!chrome()||document.querySelector('[data-menu-component]'))return;
  #|   event.preventDefault();
  #|   event.stopImmediatePropagation();
  #|   const exported=gridRequest('copy');
  #|   if(exported&&copyClipboard(event,exported))remember(JSON.parse(exported).internal);
  #| },{...options,capture:true});
  #| document.addEventListener('paste',event=>{
  #|   if(!chrome()||document.querySelector('[data-menu-component]'))return;
  #|   event.preventDefault();
  #|   event.stopImmediatePropagation();
  #|   if(!event.clipboardData)return;
  #|   const internal=clipboardFragment(event);
  #|   const html=event.clipboardData.getData('text/html');
  #|   const reply=JSON.parse(gridRequest('paste',{internal,html},internal?[]:clipboardFiles(event))||'null');
  #|   emit(reply?.accepted ? 'clipboard-applied' : 'clipboard-rejected');
  #| },{...options,capture:true});
  #| const native=CSS.supports('anchor-name','--table-selection')&&CSS.supports('top','anchor(top)')&&CSS.supports('position-try-fallbacks','flip-block');
  #| let selecting=null,resize=null,axisDrag=null,fillDrag=null,anchor=null,frame=0,lastToolbar=null;
  #| let parkedGridFocus = null;
  #| const insertGuide=document.createElement('div');insertGuide.className='blocks-table-insert-guide';insertGuide.dataset.hoverAffordance='';insertGuide.hidden=true;document.body.append(insertGuide);
  #| const dropGuide=document.createElement('div');dropGuide.className='blocks-table-insert-guide';dropGuide.dataset.tableDropPlaceholder='';dropGuide.hidden=true;document.body.append(dropGuide);
  #| const set=(element,key,value)=>{if(element.style.getPropertyValue(key)!==value)element.style.setProperty(key,value);};
  #| const tableNodes=(table,selector)=>[...(table?.querySelectorAll(selector)||[])].filter(node=>node.closest('table')===table);
  #| const tableBlock=(root,table)=>table ? root.querySelector(`[data-table-id="${CSS.escape(table)}"]`) : null;
  #| const axesFor=block=>block?.querySelector(':scope > [data-table-axis-controls]');
  #| const columnsFor=block=>block?.querySelector(':scope > .blocks-table-scroller > .blocks-table-grid > [data-table-column-selectors]');
  #| const axisButtons=block=>[...(axesFor(block)?.querySelectorAll('[data-table-axis]')??[]),...(columnsFor(block)?.querySelectorAll('[data-table-axis]')??[])];
  #| const gridFor=block=>block?.querySelector(':scope > .blocks-table-scroller > .blocks-table-grid > table');
  #| // Keep measured geometry only for tables that currently own editing chrome.
  #| const axisGeometry=new Map();
  #| const px=value=>value+'px';
  #| const updateGuide=(guide,geometry)=>{
  #|   const column=guide.dataset.guideAxis==='column';
  #|   const track=(column?geometry.columns:geometry.rows).get(guide.dataset.guideTarget);
  #|   if(!track)return false;
  #|   set(guide,'--guide-edge',px(track.start+(guide.dataset.guideEdge==='after'?track.size:0)));
  #|   if(column)set(guide,'--guide-length',px(geometry.height));
  #|   return true;
  #| };
  #| const measureAxes=entry=>{
  #|   const {table,tracks,layer,guides}=entry;
  #|   const box=table.getBoundingClientRect();
  #|   const scale=box.width/(parseFloat(getComputedStyle(table).width)||box.width)||1;
  #|   const measure=(nodes,key,horizontal)=>new Map(Array.from(nodes,node=>{
  #|     const bounds=node.getBoundingClientRect();
  #|     return [node.dataset[key],{
  #|       start:(horizontal?bounds.left-box.left:bounds.top-box.top)/scale,
  #|       size:(horizontal?bounds.width:bounds.height)/scale,
  #|     }];
  #|   }));
  #|   const geometry={
  #|     rows:measure(table.rows,'tableRow',false),
  #|     columns:measure(tracks.children,'columnTrack',true),
  #|     height:box.height/scale,
  #|   };
  #|   const controls=layer.querySelectorAll('[data-table-axis=row],[data-table-insert=row],[data-resize-row]');
  #|   for(const control of controls){
  #|     const data=control.dataset;
  #|     const track=geometry.rows.get(data.resizeRow??data.tableTarget);
  #|     if(!track)continue;
  #|     set(control,'--axis-start',px(track.start));
  #|     set(control,'--axis-size',px(track.size));
  #|   }
  #|   entry.geometry=geometry;
  #|   for(const guide of guides.children)if(!guide.hidden&&!updateGuide(guide,geometry))guide.hidden=true;
  #| };
  #| const watchAxes=block=>{
  #|   const existing=axisGeometry.get(block);
  #|   if(existing)return existing;
  #|   const table=gridFor(block),layer=axesFor(block);
  #|   if(!table||!layer)return null;
  #|   const scroller=table.closest('.blocks-table-scroller');
  #|   const tracks=table.parentElement.querySelector(':scope > [data-table-column-tracks]');
  #|   const guides=table.parentElement.querySelector(':scope > [data-table-guide-layer]');
  #|   const listeners=new AbortController();
  #|   const ancestors=[];
  #|   for(let outer=block.parentElement.closest('.blocks-table');outer;outer=outer.parentElement.closest('.blocks-table')){
  #|     ancestors.push(outer);
  #|   }
  #|   const outermost=ancestors.at(-1);
  #|   if(outermost)layer.setAttribute('data-nested-table-controls','');
  #|   // For nested chrome, the outer table supplies a scrolling containing block.
  #|   const syncOrigin=()=>{
  #|     if(!outermost)return;
  #|     const origin=outermost.getBoundingClientRect(),bounds=block.getBoundingClientRect();
  #|     const scale=bounds.width/(parseFloat(getComputedStyle(block).width)||bounds.width)||1;
  #|     set(layer,'--nested-table-top',px((bounds.top-origin.top)/scale));
  #|     set(layer,'--nested-table-left',px((bounds.left-origin.left)/scale));
  #|     set(layer,'--nested-table-width',px(bounds.width/scale));
  #|     set(layer,'--nested-table-height',px(bounds.height/scale));
  #|   };
  #|   const entry={table,tracks,layer,guides};
  #|   const enclosingScrollers=ancestors.map(outer=>outer.querySelector(':scope > .blocks-table-scroller'));
  #|   let pending=0;
  #|   const schedule=()=>{
  #|     if(!pending)pending=requestAnimationFrame(()=>{
  #|       pending=0;
  #|       if(block.isConnected){
  #|         syncOrigin();
  #|         measureAxes(entry);
  #|       }
  #|     });
  #|   };
  #|   const observer=new ResizeObserver(schedule);
  #|   const enclosingTables=ancestors.map(gridFor);
  #|   const enclosingBodies=enclosingTables.flatMap(table=>Array.from(table.tBodies));
  #|   let observed=new Set();
  #|   const observeTracks=()=>{
  #|     const enclosingRows=enclosingTables.flatMap(table=>Array.from(table.rows));
  #|     const next=new Set([table,scroller,...table.rows,...tracks.children,...enclosingRows,...enclosingScrollers]);
  #|     for(const node of observed)if(!next.has(node))observer.unobserve(node);
  #|     for(const node of next)if(!observed.has(node))observer.observe(node,{box:'border-box'});
  #|     observed=next;
  #|   };
  #|   const changes=new MutationObserver(()=>{observeTracks();schedule();});
  #|   for(const element of [table.tBodies[0],tracks,layer,...enclosingBodies]){
  #|     changes.observe(element,{childList:true});
  #|   }
  #|   observeTracks();
  #|   for(const enclosing of enclosingScrollers)enclosing.addEventListener('scroll',syncOrigin,{signal:listeners.signal,passive:true});
  #|   window.addEventListener('resize',schedule,{signal:listeners.signal});
  #|   entry.dispose=()=>{
  #|     cancelAnimationFrame(pending);
  #|     listeners.abort();
  #|     changes.disconnect();
  #|     observer.disconnect();
  #|     layer.removeAttribute('data-nested-table-controls');
  #|   };
  #|   axisGeometry.set(block,entry);
  #|   syncOrigin();
  #|   measureAxes(entry);
  #|   return entry;
  #| };
  #| const showGuide=(guide,block,axis,target,after=true)=>{
  #|   const entry=watchAxes(block);
  #|   if(!entry)return false;
  #|   if(guide.parentElement!==entry.guides)entry.guides.append(guide);
  #|   guide.dataset.guideAxis=axis;
  #|   guide.dataset.guideTarget=target;
  #|   guide.dataset.guideEdge=after?'after':'before';
  #|   return updateGuide(guide,entry.geometry);
  #| };
  #| const axisLayout = block => {
  #|   const table = gridFor(block);
  #|   const layer = axesFor(block);
  #|   if (!table || !layer) return null;
  #|   // Cell gestures and keyboard selection also work while the controls are hidden.
  #|   const box = table.getBoundingClientRect(), style = getComputedStyle(table);
  #|   const scaleX = box.width / (parseFloat(style.width) || box.width) || 1;
  #|   const cols = tableNodes(table, 'col');
  #|   const fixed = cols.reduce((sum, col) => sum + (col.hasAttribute('data-fill-column') ? 0 : parseFloat(col.style.width) || 0), 0);
  #|   let left = box.left;
  #|   const columns = cols.map(col => {
  #|     const width = col.hasAttribute('data-fill-column')
  #|       ? Math.max(80 * scaleX, box.width - fixed * scaleX)
  #|       : (parseFloat(col.style.width) || col.getBoundingClientRect().width / scaleX) * scaleX;
  #|     const value = {id: col.dataset.tableColumn, left, right: left + width, width};
  #|     left += width;
  #|     return value;
  #|   });
  #|   const rows = tableNodes(table, 'tr').map(row => ({id: row.dataset.tableRow, ...row.getBoundingClientRect().toJSON()}));
  #|   return {block, table, layer, box, columns, rows};
  #| };
  #| // Every grid gesture crosses the next axis midpoint before changing its endpoint.
  #| const midpointEndpoint=(axes,current,position,horizontal)=>{let index=axes.findIndex(axis=>axis.id===current);if(index<0)return current;const midpoint=axis=>horizontal?(axis.left+axis.right)/2:(axis.top+axis.bottom)/2;while(index+1<axes.length&&position>midpoint(axes[index+1]))index++;while(index>0&&position<midpoint(axes[index-1]))index--;return axes[index].id;};
  #| const dragEndpoint=(layout,mode,row,column,event)=>({row:mode==='column'?row:midpointEndpoint(layout.rows,row,event.clientY,false),column:mode==='row'?column:midpointEndpoint(layout.columns,column,event.clientX,true)});
  #| const compactToolbar = matchMedia('(max-width: 600px)');
  #| const place=(root,tools,cells,selectors,grid)=>{
  #|   const toolbar=tools?.querySelector('[data-grid-toolbar]');
  #|   if (!toolbar || !cells.size) {
  #|     anchor?.remove();
  #|     anchor = lastToolbar = parkedGridFocus = null;
  #|     return;
  #|   }
  #|   const wasOffscreen = tools.hasAttribute('data-selection-offscreen');
  #|   const pane = root.closest('[data-editor-scrollport]');
  #|   const anchored = native && !pane;
  #|   const { top, bottom, left, right, vertical } = overlayViewport(pane);
  #|   // Selected cells keep their real coordinates even when a table clips them.
  #|   let clipLeft = left, clipRight = right;
  #|   for (let scroller = grid.closest('.blocks-table-scroller'); scroller;
  #|        scroller = scroller.parentElement.closest('.blocks-table-scroller')) {
  #|     const x = scroller.getBoundingClientRect().left + scroller.clientLeft;
  #|     clipLeft = Math.max(clipLeft, x);
  #|     clipRight = Math.min(clipRight, x + scroller.clientWidth);
  #|   }
  #|   const colors = tools.querySelector('[data-grid-colors]');
  #|   const fill = tools.querySelector('[data-grid-fill]');
  #|   if (fill) {
  #|     const cell = cells.values().next().value;
  #|     const cornerVisible = cell.right > clipLeft + 4 && cell.right <= clipRight + .5 &&
  #|       cell.right + 5 <= right && cell.bottom > top + 4 && cell.bottom + 5 <= bottom;
  #|     fill.hidden = !cornerVisible;
  #|     if (cornerVisible) {
  #|       fill.dataset.positioning = anchored ? 'anchor' : 'fallback';
  #|       const origin = fill.offsetParent?.getBoundingClientRect();
  #|       set(fill, 'left', `${cell.right - 4 - (origin?.left ?? 0)}px`);
  #|       set(fill, 'top', `${cell.bottom - 4 - (origin?.top ?? 0)}px`);
  #|     }
  #|   }
  #|   if (compactToolbar.matches) {
  #|     anchor?.remove();
  #|     anchor = null;
  #|     tools.removeAttribute('data-selection-offscreen');
  #|     toolbar.dataset.positioning = 'docked';
  #|     toolbar.style.removeProperty('left');
  #|     toolbar.style.removeProperty('top');
  #|     if (colors) {
  #|       colors.dataset.positioning = 'sheet';
  #|       colors.style.removeProperty('left');
  #|       colors.style.removeProperty('top');
  #|       colors.style.visibility = 'visible';
  #|       syncPopupSheet(colors, 'editor', true);
  #|     }
  #|   } else {
  #|     const horizontallyVisible = box => box.right > clipLeft && box.left < clipRight;
  #|     const rects = [...cells.values()].filter(horizontallyVisible);
  #|     const offscreen = !rects.some(box => box.bottom > top && box.top < bottom);
  #|     if (offscreen && !wasOffscreen && tools.contains(document.activeElement)) {
  #|       parkedGridFocus = document.activeElement;
  #|     }
  #|     tools.toggleAttribute('data-selection-offscreen', offscreen);
  #|     if (offscreen) { anchor?.remove(); anchor = null; return; }
  #|     if (root.dataset.gridAxis === 'column' || root.dataset.gridAxis === 'table') {
  #|       for (const button of selectors) {
  #|         const box = button.getBoundingClientRect();
  #|         if (horizontallyVisible(box)) rects.push(box);
  #|       }
  #|     }
  #|     const rect = {
  #|       left: Math.max(clipLeft, Math.min(...rects.map(box => box.left))),
  #|       right: Math.min(clipRight, Math.max(...rects.map(box => box.right))),
  #|       top: Math.min(...rects.map(box => box.top)),
  #|       bottom: Math.max(...rects.map(box => box.bottom)),
  #|     };
  #|     const gap = 8;
  #|     if (root.dataset.gridAxis === 'cells') {
  #|       const columns = columnsFor(grid.closest('[data-table-id]'))?.getBoundingClientRect();
  #|       // Keep column selectors clickable when extending a cell selection.
  #|       const toolbarBottom = rect.top - gap;
  #|       if (columns?.height && toolbarBottom > columns.top &&
  #|           toolbarBottom - toolbar.offsetHeight < columns.bottom) rect.top = columns.top;
  #|     }
  #|     const parent = root.closest('[data-editor-ui]'), base = parent.getBoundingClientRect();
  #|     const name = `--${id}-grid-selection`;
  #|     if (!anchor?.isConnected) {
  #|       anchor = document.createElement('span');
  #|       anchor.className = 'editor-grid-anchor';
  #|       anchor.setAttribute('aria-hidden', 'true');
  #|       anchor.style.anchorName = name;
  #|       parent.prepend(anchor);
  #|     }
  #|     set(anchor, 'left', px(rect.left - base.left + parent.scrollLeft));
  #|     set(anchor, 'top', px(rect.top - base.top + parent.scrollTop));
  #|     set(anchor, 'width', px(rect.right - rect.left));
  #|     set(anchor, 'height', px(rect.bottom - rect.top));
  #|     toolbar.dataset.positioning = anchored ? 'anchor' : 'fallback';
  #|     set(toolbar, '--grid-anchor', name);
  #|     if (anchored) {
  #|       toolbar.style.removeProperty('left');
  #|       toolbar.style.removeProperty('top');
  #|     } else set(toolbar, '--editor-overlay-max-width', px(Math.max(0, right - left - 2 * gap)));
  #|     const box = toolbar.getBoundingClientRect();
  #|     set(toolbar, '--grid-toolbar-width', px(box.width));
  #|     if (!anchored) {
  #|       const host = toolbar.offsetParent, origin = host.getBoundingClientRect();
  #|       const above = rect.top - box.height - gap, below = rect.bottom + 12;
  #|       const y = vertical(above, below, box.height, true);
  #|       set(toolbar, 'left', px(Math.max(left + gap, Math.min(rect.left, right - box.width - gap)) - origin.left + host.scrollLeft));
  #|       set(toolbar, 'top', px(y - origin.top + host.scrollTop));
  #|     }
  #|     if (colors) {
  #|       syncPopupSheet(colors, 'editor', false);
  #|       colors.removeAttribute('popover');
  #|       colors.dataset.positioning = anchored ? 'anchor' : 'fallback';
  #|       if (anchored) {
  #|         colors.style.removeProperty('left');
  #|         colors.style.removeProperty('top');
  #|       } else {
  #|         const c = colors.getBoundingClientRect(), t = toolbar.getBoundingClientRect();
  #|         const trigger = toolbar.querySelector('.editor-color-split').getBoundingClientRect();
  #|         const host = colors.offsetParent, origin = host.getBoundingClientRect();
  #|         const y = vertical(t.top - c.height - 6, t.bottom + 6, c.height, false);
  #|         set(colors, 'left', px(Math.max(left + gap, Math.min(trigger.left, right - c.width - gap)) - origin.left + host.scrollLeft));
  #|         set(colors, 'top', px(y - origin.top + host.scrollTop));
  #|       }
  #|       colors.style.visibility = 'visible';
  #|     }
  #|   }
  #|   toolbar.dataset.pointerSelection=root.dataset.gridInput||'true';toolbar.style.visibility='visible';
  #|   if(toolbar!==lastToolbar){lastToolbar=toolbar;if(root.dataset.gridInput==='false')toolbar.querySelector('button')?.focus({preventScroll:true});else toolbar.focus({preventScroll:true});}
  #|   if (wasOffscreen) {
  #|     const menu = tools.querySelector('[data-menu-component]');
  #|     if (menu) syncMenu(menu.id);
  #|     else if (parkedGridFocus?.isConnected && document.activeElement === document.body) {
  #|       parkedGridFocus.focus({ preventScroll: true });
  #|     }
  #|     parkedGridFocus = null;
  #|   }
  #| };
  #| let pinnedAxes=new Set(),pinnedTables=new Set(),pinnedHandle=null,paintedCells=new Set(),pressedAxes=new Set();
  #| // Preserve controls before hover suppression paints, without reading layout.
  #| const syncPins=()=>{
  #|   const root=owner(),container=composition();if(!root||!container)return;
  #|   const tools=container.querySelectorAll(':scope > [data-editor-chrome] [data-retain-table-axes], :scope > [data-table-selection]');
  #|   const tables=new Set([...tools].flatMap(tool=>JSON.parse(tool.dataset.retainTableAxes)));
  #|   if(resize)tables.add(resize.table);
  #|   const next=new Set();
  #|   pinnedTables=new Set([...tables].map(table=>tableBlock(root,table)).filter(Boolean));
  #|   for(const block of pinnedTables){
  #|     for(const button of axisButtons(block))next.add(button);
  #|   }
  #|   for(const button of pinnedAxes)if(!next.has(button))button.dataset.hoverPinned='false';
  #|   for(const button of next)if(!pinnedAxes.has(button))button.dataset.hoverPinned='true';
  #|   pinnedAxes=next;
  #|   const target=container.querySelector(':scope > [data-editor-chrome] [data-command-menu][data-menu-anchor="trigger"]')?.dataset.menuTarget;
  #|   const handle=axesFor(tableBlock(root,target))?.querySelector('[data-table-block-handle]')||null;
  #|   if(pinnedHandle!==handle){
  #|     if(pinnedHandle){pinnedHandle.dataset.hoverPinned='false';pinnedHandle.setAttribute('aria-expanded','false');}
  #|     if(handle){handle.dataset.hoverPinned='true';handle.setAttribute('aria-expanded','true');}
  #|     pinnedHandle=handle;
  #|   }
  #|   syncAxisGeometry();
  #| };
  #| let selectionGeometry=null;
  #| const updateSelectionGeometry=(root,grid)=>{
  #|   if(selectionGeometry&&selectionGeometry.root===root&&selectionGeometry.grid===grid)return;
  #|   if(selectionGeometry){
  #|     selectionGeometry.listeners.abort();
  #|     selectionGeometry.observer.disconnect();
  #|     selectionGeometry=null;
  #|     cancelAnimationFrame(frame);
  #|     frame=0;
  #|   }
  #|   if(!grid)return;
  #|   const listeners=new AbortController();
  #|   const observer=new ResizeObserver(schedule);
  #|   selectionGeometry={root,grid,listeners,observer};
  #|   observer.observe(root);
  #|   observer.observe(grid);
  #|   const signal=listeners.signal;
  #|   window.addEventListener('scroll',event=>{
  #|     const source=event.target;
  #|     if(source instanceof Element&&!root.contains(source)&&!source.contains(root))return;
  #|     const pane=root.closest('[data-editor-scrollport]');
  #|     if(pane&&(pane.scrollTop < -1||pane.scrollTop > pane.scrollHeight-pane.clientHeight+1))return;
  #|     schedule();
  #|   },{signal,capture:true,passive:true});
  #|   window.addEventListener('resize',schedule,{signal});
  #|   window.visualViewport?.addEventListener('resize',schedule,{signal});
  #| };
  #| const paint=()=>{
  #|   const root=owner();
  #|   if(!root){updateSelectionGeometry(null,null);return;}
  #|   const tools=chrome();
  #|   if(!tools && root.dataset.gridTable){root.dataset.gridTable='';root.dataset.gridTarget='';root.dataset.gridAxis='';}
  #|   const axis=root.dataset.gridAxis;
  #|   const block=tools && tableBlock(root,root.dataset.gridTable);
  #|   const grid=gridFor(block);
  #|   updateSelectionGeometry(root,grid);
  #|   const rowIds=tableNodes(grid,'tr').map(row=>row.dataset.tableRow),columnIds=tableNodes(grid,'col').map(col=>col.dataset.tableColumn);
  #|   const between=(ids,a,b,value)=>{const left=ids.indexOf(a),right=ids.indexOf(b),at=ids.indexOf(value);return left>=0&&right>=0&&at>=Math.min(left,right)&&at<=Math.max(left,right);};
  #|   let selectedRows=rowIds.filter(row=>(axis==='column'||axis==='table')||between(rowIds,root.dataset.gridAnchorRow,root.dataset.gridFocusRow,row)),selectedColumns=columnIds.filter(column=>(axis==='row'||axis==='table')||between(columnIds,root.dataset.gridAnchorColumn,root.dataset.gridFocusColumn,column));
  #|   let changed=true;const all=tableNodes(grid,'[data-table-cell]');
  #|   const axes=cell=>{const r=rowIds.indexOf(cell.dataset.cellRow),c=columnIds.indexOf(cell.dataset.cellColumn);return [rowIds.slice(r,r+Number(cell.dataset.cellRows||1)),columnIds.slice(c,c+Number(cell.dataset.cellColumns||1))];};
  #|   while(changed){changed=false;for(const cell of all){const [rs,cs]=axes(cell);if(rs.some(row=>selectedRows.includes(row))&&cs.some(column=>selectedColumns.includes(column))){for(const row of rs)if(!selectedRows.includes(row)){selectedRows.push(row);changed=true;}for(const column of cs)if(!selectedColumns.includes(column)){selectedColumns.push(column);changed=true;}}}}
  #|   const selected=all.filter(cell=>{
  #|     const [rows,columns]=axes(cell);
  #|     return rows.some(row=>selectedRows.includes(row)) && columns.some(column=>selectedColumns.includes(column));
  #|   });
  #|   const cells=new Map(selected.map(cell=>[cell,cell.getBoundingClientRect()]));
  #|   const boxes=[...cells.values()];
  #|   for(const cell of paintedCells)if(!cells.has(cell)){
  #|     cell.removeAttribute('data-cell-selected');
  #|     for(const edge of ['top','bottom','left','right'])cell.removeAttribute('data-selection-'+edge);
  #|   }
  #|   for(const [cell,box] of cells){
  #|     cell.toggleAttribute('data-cell-selected',true);
  #|     const epsilon=1;
  #|     const adjoining=(edge)=>boxes.some(peer=>peer!==box&&(edge==='top'?Math.abs(peer.bottom-box.top)<epsilon&&peer.right>box.left&&peer.left<box.right:edge==='bottom'?Math.abs(peer.top-box.bottom)<epsilon&&peer.right>box.left&&peer.left<box.right:edge==='left'?Math.abs(peer.right-box.left)<epsilon&&peer.bottom>box.top&&peer.top<box.bottom:Math.abs(peer.left-box.right)<epsilon&&peer.bottom>box.top&&peer.top<box.bottom));
  #|     for(const edge of ['top','bottom','left','right'])cell.toggleAttribute('data-selection-'+edge,!adjoining(edge));
  #|   }
  #|   paintedCells=new Set(selected);
  #|   const buttons=axisButtons(block).filter(button=>
  #|     axis==='table'||button.dataset.tableAxis!=='table'&&button.dataset.tableAxis===axis&&(axis==='column'?selectedColumns:selectedRows).includes(button.dataset.tableTarget));
  #|   const nextPressed=new Set(buttons);
  #|   for(const button of pressedAxes)if(!nextPressed.has(button))button.setAttribute('aria-pressed','false');
  #|   for(const button of buttons)if(button.getAttribute('aria-pressed')!=='true')button.setAttribute('aria-pressed','true');
  #|   pressedAxes=nextPressed;
  #|   place(root,tools,cells,buttons,grid);
  #| };
  #| const schedule=()=>{if(!frame&&(selectionGeometry||paintedCells.size||chrome()))frame=requestAnimationFrame(()=>{frame=0;paint();});};
  #| const positionInsert=button=>{
  #|   button ||= document.activeElement?.closest?.('[data-table-insert]');
  #|   if(!button||!owner()?.contains(button)||!hoverAllowed()){insertGuide.hidden=true;return;}
  #|   insertGuide.dataset.hoverPinned='false';
  #|   insertGuide.hidden=!showGuide(insertGuide,button.closest('[data-table-id]'),button.dataset.tableInsert,button.dataset.tableTarget,button.dataset.insertAfter==='true');
  #| };
  #| document.addEventListener('pointerover',event=>positionInsert(event.target.closest?.('[data-table-insert]')),options);
  #| document.addEventListener('focusin',event=>positionInsert(event.target.closest?.('[data-table-insert]')),options);
  #| let observedContainer,observedChrome,mountFrame=0;
  #| const updatePins=()=>{
  #|   syncPins();
  #|   syncCellSelector();
  #|   if(!hoverAllowed()&&!selecting&&!axisDrag&&!resize&&!fillDrag){hoverBoundary(null);insertGuide.hidden=true;}
  #| };
  #| const observer=new MutationObserver(records=>{
  #|   const compositionChanged=records.some(record=>{
  #|     if(record.target!==observedContainer || record.type!=='childList')return false;
  #|     const changed=[...record.addedNodes,...record.removedNodes];
  #|     return changed.some(node=>node.matches?.('.blocks-editor,[data-editor-chrome],[data-table-selection]'));
  #|   });
  #|   if(compositionChanged){bindChrome();schedule();}
  #|   updatePins();
  #| });
  #| function bindChrome(){
  #|   const container=composition(),editorChrome=container?.querySelector(':scope > [data-editor-chrome]');
  #|   if(container!==observedContainer||editorChrome!==observedChrome){
  #|     observer.disconnect();
  #|     observedContainer=container;observedChrome=editorChrome;
  #|     if(container)observer.observe(container,{childList:true});
  #|     if(editorChrome)observer.observe(editorChrome,{childList:true,subtree:true,attributes:true,attributeFilter:['data-retain-table-axes','data-menu-target','data-menu-anchor']});
  #|   }
  #| }
  #| document.addEventListener('ourdocs-editor-view',event=>{if(event.detail===id){bindChrome();updatePins();schedule();}},options);
  #| registry.set(id,{paint(){bindChrome();syncPins();paint();}});
  #| mountFrame=requestAnimationFrame(()=>{bindChrome();updatePins();schedule();});
  #| const cancelAxis=()=>{axisDrag?.feedback?.dispose();axisDrag=null;dropGuide.hidden=true;document.documentElement.classList.remove('editor-reordering-table');};
  #| const paintAxis=(x,y)=>{
  #|   if(!axisDrag)return;const table=[...owner().querySelectorAll('[data-table-id]')].find(el=>el.dataset.tableId===axisDrag.table)?.querySelector('table');if(!table){cancelAxis();return;}
  #|   if(!axisDrag.active){if(Math.hypot(x-axisDrag.x,y-axisDrag.y)<6)return;axisDrag.active=true;axisDrag.feedback=feedback(id,axisDrag.table,axisDrag.axis);document.documentElement.classList.add('editor-reordering-table');}axisDrag.feedback.move(x,y);
  #|   const column=axisDrag.axis==='column',layout=axisLayout(table.closest('[data-table-id]')),cells=column?layout.columns:layout.rows,rect=layout.box,scroller=table.closest('.blocks-table-scroller').getBoundingClientRect();
  #|   if(x<scroller.left-48||x>scroller.right+48||y<rect.top-96||y>rect.bottom+48){axisDrag.target='';dropGuide.hidden=true;return;}
  #|   let nearest=null,distance=Infinity;for(const box of cells){const d=Math.abs((column?x:y)-(column?(box.left+box.right)/2:(box.top+box.bottom)/2));if(d<distance){nearest=box;distance=d;}}
  #|   if(!nearest)return;const box=nearest,after=column?x>(box.left+box.right)/2:y>(box.top+box.bottom)/2;axisDrag.target=box.id;axisDrag.after=after;
  #|   const selectedIds=axisButtons(layout.block).filter(button=>button.getAttribute('aria-pressed')==='true').map(button=>button.dataset.tableTarget);
  #|   dropGuide.hidden=selectedIds.includes(axisDrag.target)||!showGuide(dropGuide,layout.block,axisDrag.axis,axisDrag.target,after);
  #| };
  #| const boundaryGuide=document.createElement('div');boundaryGuide.className='blocks-table-boundary-guide';boundaryGuide.dataset.hoverAffordance='';document.body.append(boundaryGuide);
  #| let touchTable=null,touchCell=null,hoverCell=null;
  #| let mountedCell=null,cellSelector=null;
  #| const ownedCell=target=>{
  #|   const cell=target?.closest?.('[data-table-cell]');
  #|   return cell&&owner()?.contains(cell)?cell:null;
  #| };
  #| const syncCellSelector=()=>{
  #|   const hovered=hoverAllowed()&&!chrome()&&!resize;
  #|   const focused=document.activeElement;
  #|   const keyboardCell=hovered&&(focused?.matches('[data-table-cell]:focus-visible')||
  #|     focused===cellSelector)?ownedCell(focused):null;
  #|   const candidate=selecting?.cell?mountedCell:hovered&&(keyboardCell||hoverCell||touchCell);
  #|   let cell=ownedCell(candidate);
  #|   if(!cell&&selecting?.cell){
  #|     const root=owner();
  #|     cell=root?.querySelector(`[data-table-cell="${CSS.escape(selecting.cell)}"]`);
  #|   }
  #|   const table=cell?.closest('[data-table-id]');
  #|   const label=table?.dataset.selectCellLabel;
  #|   if(!label){
  #|     cellSelector?.remove();
  #|     cellSelector=null;mountedCell=null;
  #|     return;
  #|   }
  #|   if(cell!==mountedCell||cellSelector?.parentElement!==cell){
  #|     cellSelector?.remove();
  #|     const button=document.createElement('button');
  #|     button.type='button';
  #|     button.className='blocks-table-cell-select';
  #|     button.contentEditable='false';
  #|     button.tabIndex=-1;
  #|     button.dataset.tableCellSelect='';
  #|     button.dataset.hoverAffordance='';
  #|     button.dataset.tableOwner=table.dataset.tableId;
  #|     button.dataset.tableTarget=cell.dataset.tableCell;
  #|     // Prepend to keep the body's keyed children and their order intact.
  #|     cell.prepend(button);
  #|     mountedCell=cell;
  #|     cellSelector=button;
  #|   }
  #|   if(cellSelector.dataset.tooltip!==label){
  #|     cellSelector.dataset.tooltip=label;
  #|     cellSelector.setAttribute('aria-label',label);
  #|   }
  #| };
  #| const setTouchTable = table => {
  #|   if (table === touchTable) return;
  #|   touchTable?.removeAttribute('data-table-touch');
  #|   touchTable = table;
  #|   if (table) table.dataset.tableTouch = '';
  #|   syncAxisGeometry();
  #| };
  #| document.addEventListener('ourdocs-touch-tap', event => {
  #|   if(event.target!==owner())return;
  #|   touchCell=ownedCell(event.detail);
  #|   setTouchTable(touchCell?.closest('[data-table-id]')??null);
  #|   syncCellSelector();
  #| }, options);
  #| let hoverTable=null,hoverState={phase:'idle'},hoverTimer=0,boundaryTimer=0,boundaryKey='';
  #| const syncAxisGeometry=()=>{
  #|   const root=owner();
  #|   const active=new Set([hoverTable,touchTable]);
  #|   if(resize)active.add(resize.block);
  #|   if(pinnedHandle)active.add(pinnedHandle.closest('[data-table-id]'));
  #|   for(const block of pinnedTables)active.add(block);
  #|   for(let block=document.activeElement?.closest('[data-table-id]');block;block=block.parentElement.closest('[data-table-id]')){
  #|     active.add(block);
  #|   }
  #|   for(const [block,entry] of axisGeometry){
  #|     if(active.has(block)&&root?.contains(block)&&entry.layer.isConnected&&entry.table.isConnected)continue;
  #|     entry.dispose();
  #|     axisGeometry.delete(block);
  #|   }
  #|   for(const block of active)if(block&&root?.contains(block))watchAxes(block);
  #| };
  #| const syncFocus=()=>{syncAxisGeometry();syncCellSelector();};
  #| document.addEventListener('focusin',syncFocus,options);
  #| document.addEventListener('focusout',()=>queueMicrotask(()=>{if(!abort.signal.aborted)syncFocus();}),options);
  #| document.addEventListener('pointerout',event=>{
  #|   if(event.pointerType==='touch'||event.relatedTarget||!hoverCell)return;
  #|   hoverCell=null;
  #|   syncCellSelector();
  #| },options);
  #| // The visible table can outlive its active phase while crossing a gap or entering another table.
  #| const transitionHover=(phase,block,event)=>{
  #|   clearTimeout(hoverTimer);
  #|   hoverState={phase,block,event};
  #|   if(phase==='pending'){
  #|     hoverTimer=setTimeout(()=>{
  #|       const pointer=hoverState.event;
  #|       if(!hoverAllowed()||!block.isConnected){
  #|         transitionHover(hoverTable?'active':'idle',hoverTable);
  #|         return;
  #|       }
  #|       hoverTable?.removeAttribute('data-table-hover');
  #|       hoverTable=block;
  #|       block.dataset.tableHover='';
  #|       syncAxisGeometry();
  #|       transitionHover('active',block);
  #|       hoverBoundary(boundaryAt(pointer,block));
  #|     },100);
  #|   }else if(phase==='leaving'){
  #|     hoverTimer=setTimeout(()=>{
  #|       hoverTable?.removeAttribute('data-table-hover');
  #|       hoverTable=null;
  #|       syncAxisGeometry();
  #|       transitionHover('idle');
  #|     },180);
  #|   }
  #| };
  #| // Content reveals chrome; its controls retain an already visible owner only.
  #| const tableHover=event=>{
  #|   if(!hoverAllowed()){
  #|     if(hoverState.phase==='pending'||hoverState.phase==='leaving')transitionHover(hoverTable?'active':'idle',hoverTable);
  #|     return null;
  #|   }
  #|   const root=owner();
  #|   if(event.pointerType!=='touch'){
  #|     touchCell=null;
  #|     const cell=ownedCell(event.target);
  #|     if(cell!==hoverCell){
  #|       hoverCell=cell;
  #|       syncCellSelector();
  #|     }
  #|   }
  #|   const controls=event.target.closest?.('[data-table-axis-controls],[data-table-column-selectors],[data-table-hover-zones],[data-block-rail]'),controlOwner=controls?.dataset.tableAxisControls||controls?.dataset.tableColumnSelectors||controls?.dataset.tableHoverZones||controls?.dataset.tableOwner;
  #|   const content=controls?null:event.target.closest?.('[data-table-content]'),block=content?.closest('[data-table-id]');
  #|   if(hoverTable&&(block===hoverTable||!block&&controlOwner===hoverTable.dataset.tableId)){
  #|     if(hoverState.phase!=='active')transitionHover('active',hoverTable);
  #|     return hoverTable;
  #|   }
  #|   if(block&&root?.contains(block)){
  #|     if(hoverState.phase==='pending'&&hoverState.block===block)hoverState.event=event;
  #|     else transitionHover('pending',block,event);
  #|   }else if(hoverTable){
  #|     if(hoverState.phase!=='leaving')transitionHover('leaving',hoverTable);
  #|   }else if(hoverState.phase!=='idle')transitionHover('idle');
  #|   return null;
  #| };
  #| const boundaryAt=(event,hoveredTable)=>{
  #|   const source=event.target;
  #|   if(!owner()?.contains(source)||source.closest?.('[data-table-cell-select],[data-table-axis],[data-table-insert],button')||!hoverAllowed())return null;
  #|   const input=document[Symbol.for('ourdocs.blocks.input.v1')]?.entries.get(id)?.state;
  #|   if(input?.readOnly||input?.composing)return null;
  #|   const block=source.closest?.('[data-table-id]');
  #|   if(!block||hoveredTable&&block!==hoveredTable)return null;
  #|   const grip=source.closest('[data-resize-column],[data-resize-row]');
  #|   if(grip)return{block,axis:grip.hasAttribute('data-resize-column')?'column':'row',target:grip.dataset.resizeColumn||grip.dataset.resizeRow};
  #|   const cell=source.closest('[data-table-cell]');if(!cell)return null;
  #|   const rect=cell.getBoundingClientRect(),table=cell.closest('table');
  #|   const edges=[
  #|     ['column',cell.colSpan-1,Math.abs(event.clientX-rect.right)],
  #|     ['column',-1,Math.abs(event.clientX-rect.left)],
  #|     ['row',cell.rowSpan-1,Math.abs(event.clientY-rect.bottom)],
  #|     ['row',-1,Math.abs(event.clientY-rect.top)],
  #|   ].filter(([, ,distance])=>distance<=4).sort((left,right)=>left[2]-right[2]);
  #|   for(const [axis,offset] of edges){
  #|     const column=axis==='column',key=column?'tableColumn':'tableRow';
  #|     const tracks=tableNodes(table,column?'col':'tr');
  #|     const start=tracks.findIndex(track=>track.dataset[key]===(column?cell.dataset.cellColumn:cell.dataset.cellRow));
  #|     const target=start<0?null:tracks[start+offset]?.dataset[key];
  #|     if(target)return {block,axis,target};
  #|   }
  #|   return null;
  #| };
  #| const hoverBoundary=hit=>{
  #|   const root=owner(),axis=hit?.axis||'';
  #|   if(root&&root.dataset.gridResizeAxis!==axis)root.dataset.gridResizeAxis=axis;
  #|   const key=hit?JSON.stringify([hit.block.dataset.tableId,hit.axis,hit.target]):'';
  #|   if(key===boundaryKey){
  #|     if(hit&&boundaryGuide.dataset.visible==='true')showGuide(boundaryGuide,hit.block,hit.axis,hit.target);
  #|     return;
  #|   }
  #|   clearTimeout(boundaryTimer);
  #|   boundaryKey=key;
  #|   boundaryGuide.dataset.visible='false';
  #|   if(hit)boundaryTimer=setTimeout(()=>{
  #|     if(hoverAllowed()&&hit.block.isConnected&&showGuide(boundaryGuide,hit.block,hit.axis,hit.target)){
  #|       boundaryGuide.dataset.visible='true';
  #|     }else hoverBoundary(null);
  #|   },180);
  #| };
  #| const beginResize=(event,hit)=>{
  #|   const {axis,target,block}=hit,column=axis==='column',layout=axisLayout(block);
  #|   if(!layout)return;
  #|   const element=layout.table,node=column?tableNodes(element,'col').find(col=>col.dataset.tableColumn===target):tableNodes(element,'tr').find(row=>row.dataset.tableRow===target),box=(column?layout.columns:layout.rows).find(value=>value.id===target);
  #|   if(!node||!box)return;
  #|   event.preventDefault();event.stopImmediatePropagation();hoverBoundary(null);insertGuide.hidden=true;
  #|   const guide=document.createElement('div');guide.className='blocks-table-resize-guide';showGuide(guide,block,axis,target);
  #|   resize={element,axis,node,property:column?'width':'height',original:column?node.style.width:node.style.height,originalTable:element.style.width,block,originalGridWidth:block.style.getPropertyValue('--blocks-table-grid-width'),originalTracks:block.style.getPropertyValue('--blocks-table-columns'),fixed:Number(element.dataset.fixedWidth),hasFill:element.dataset.hasFill==='true',wasFill:column&&node.hasAttribute('data-fill-column'),table:block.dataset.tableId,target,start:column?event.clientX:event.clientY,initial:column?box.width:box.height,width:Math.round(column?box.width:box.height),guide,moved:false,releaseInput:document[Symbol.for('ourdocs.blocks.input.v1')]?.suspendInput(id)||(()=>{})};
  #|   syncPins();document.documentElement.classList.add('editor-resizing-table');document.documentElement.dataset.tableResizeAxis=axis;event.target.setPointerCapture?.(event.pointerId);
  #| };
  #| const finish=(cancel=false)=>{if(!resize)return;const value=resize;resize=null;value.node.style[value.property]=value.original;value.element.style.width=value.originalTable;value.block.style.setProperty('--blocks-table-grid-width',value.originalGridWidth);value.block.style.setProperty('--blocks-table-columns',value.originalTracks);document.documentElement.classList.remove('editor-resizing-table');delete document.documentElement.dataset.tableResizeAxis;syncPins();value.guide.remove();schedule();if(!cancel&&value.moved)emit('resize',{table:value.table,target:value.target,axis:value.axis,width:value.width});value.releaseInput();};
  #| const finishFill=(cancel=false)=>{if(!fillDrag)return;const value=fillDrag;fillDrag=null;value.preview.remove();document.documentElement.classList.remove('editor-filling-table');if(!cancel&&value.moved&&value.valid)emit('fill',{table:value.table,anchor_row:value.row,anchor_column:value.column,focus_row:value.focusRow,focus_column:value.focusColumn});value.releaseInput();};
  #| const paintFill=event=>{if(!fillDrag)return;const block=[...owner().querySelectorAll('[data-table-id]')].find(block=>block.dataset.tableId===fillDrag.table);if(!block)return;const layout=axisLayout(block),next=dragEndpoint(layout,'cells',fillDrag.focusRow,fillDrag.focusColumn,event),r=layout.rows.findIndex(row=>row.id===fillDrag.row),c=layout.columns.findIndex(column=>column.id===fillDrag.column),rr=layout.rows.findIndex(row=>row.id===next.row),cc=layout.columns.findIndex(column=>column.id===next.column);fillDrag.focusRow=next.row;fillDrag.focusColumn=next.column;fillDrag.moved=rr!==r||cc!==c;const rs=layout.rows.slice(Math.min(r,rr),Math.max(r,rr)+1).map(row=>row.id),cs=layout.columns.slice(Math.min(c,cc),Math.max(c,cc)+1).map(column=>column.id),cells=tableNodes(layout.table,'[data-table-cell]').filter(cell=>rs.includes(cell.dataset.cellRow)&&cs.includes(cell.dataset.cellColumn));fillDrag.valid=cells.length===rs.length*cs.length&&cells.every(cell=>cell.rowSpan===1&&cell.colSpan===1);const rects=cells.map(cell=>cell.getBoundingClientRect()),left=Math.min(...rects.map(r=>r.left)),top=Math.min(...rects.map(r=>r.top)),right=Math.max(...rects.map(r=>r.right)),bottom=Math.max(...rects.map(r=>r.bottom));Object.assign(fillDrag.preview.style,{left:left+'px',top:top+'px',width:right-left+'px',height:bottom-top+'px'});fillDrag.preview.dataset.invalid=String(!fillDrag.valid);};
  #| const paintSelection=event=>{if(!selecting)return;const block=[...owner().querySelectorAll('[data-table-id]')].find(block=>block.dataset.tableId===selecting.table);if(!block)return;const layout=axisLayout(block),next=dragEndpoint(layout,selecting.axis,selecting.focus_row,selecting.focus_column,event),row=next.row,column=next.column;if(selecting.focus_row!==row||selecting.focus_column!==column){selecting.focus_row=row;selecting.focus_column=column;emit('select',{...selecting,target:selecting.axis==='column'?selecting.anchor_column:selecting.axis==='row'?selecting.anchor_row:selecting.target});}};
  #| // Selection, fill and axis reordering share one continuous edge-scroll loop.
  #| let gesturePoint=null,gestureOrigin=null,gestureFrame=0,gestureTime=0;
  #| const stopGestureScroll=()=>{cancelAnimationFrame(gestureFrame);gestureFrame=0;gesturePoint=null;gestureOrigin=null;gestureTime=0;};
  #| const edgeSpeed=(position,start,end)=>position<start+32?-Math.min(20,Math.max(0,(start+32-position)/2)):position>end-32?Math.min(20,Math.max(0,(position-end+32)/2)):0;
  #| const scrollGesture=now=>{
  #|   gestureFrame=0;const active=selecting||fillDrag||axisDrag;if(!active||!gesturePoint){stopGestureScroll();return;}
  #|   const elapsed=gestureTime?Math.min(2,(now-gestureTime)/16.67):1;gestureTime=now;
  #|   if(gestureOrigin&&Math.hypot(gesturePoint.clientX-gestureOrigin.x,gesturePoint.clientY-gestureOrigin.y)>5){
  #|     const block=[...owner().querySelectorAll('[data-table-id]')].find(block=>block.dataset.tableId===active.table),scroller=block?.querySelector(':scope > .blocks-table-scroller');
  #|     if(scroller){
  #|       const chain=[];for(let node=scroller;node&&node!==document.body;node=node.parentElement)if(node.matches('.blocks-table-scroller'))chain.push(node);
  #|       const bounds=chain.map(node=>node.getBoundingClientRect()),left=Math.max(0,...bounds.map(box=>box.left)),right=Math.min(innerWidth,...bounds.map(box=>box.right)),dx=active.axis==='row'?0:edgeSpeed(gesturePoint.clientX,left,right)*elapsed;
  #|       if(dx)for(const node of chain){const before=node.scrollLeft;node.scrollLeft+=dx;if(Math.abs(node.scrollLeft-before)>.1)break;}
  #|       let consumed=false;const dy=active.axis==='column'?0:edgeSpeed(gesturePoint.clientY,0,innerHeight)*elapsed;
  #|       if(dy){for(let node=scroller.parentElement;node&&node!==document.body;node=node.parentElement){const css=getComputedStyle(node);if(node.scrollHeight>node.clientHeight+1&&/(auto|scroll)/.test(css.overflowY)){const before=node.scrollTop;node.scrollTop+=dy;if(Math.abs(node.scrollTop-before)>.1){consumed=true;break;}}}if(!consumed)window.scrollBy(0,dy);}
  #|       if(selecting)paintSelection(gesturePoint);else if(fillDrag)paintFill(gesturePoint);else if(axisDrag)paintAxis(gesturePoint.clientX,gesturePoint.clientY);
  #|     }
  #|   }
  #|   gestureFrame=requestAnimationFrame(scrollGesture);
  #| };
  #| const trackGesture=event=>{if(!gestureOrigin)gestureOrigin={x:event.clientX,y:event.clientY};gesturePoint={clientX:event.clientX,clientY:event.clientY};if(!gestureFrame)gestureFrame=requestAnimationFrame(scrollGesture);};
  #| document.addEventListener('pointerdown',event=>{
  #|   if (touchTable && !touchTable.contains(event.target) && !composition()?.querySelector('[data-editor-chrome]')?.contains(event.target)) {
  #|     touchCell=null;
  #|     setTouchTable(null);
  #|     syncCellSelector();
  #|   }
  #|   if(event.button!==0||!owner()||document[Symbol.for('ourdocs.blocks.input.v1')]?.entries.get(id)?.state.readOnly||document[Symbol.for('ourdocs.blocks.input.v1')]?.entries.get(id)?.state.composing)return;
  #|   const fill=event.target.closest?.('[data-grid-fill]');if(fill&&chrome()?.contains(fill)){event.preventDefault();event.stopImmediatePropagation();const preview=document.createElement('div');preview.className='blocks-table-fill-preview';document.body.append(preview);fillDrag={table:fill.dataset.tableOwner,row:fill.dataset.sourceRow,column:fill.dataset.sourceColumn,focusRow:fill.dataset.sourceRow,focusColumn:fill.dataset.sourceColumn,preview,moved:false,valid:true,releaseInput:document[Symbol.for('ourdocs.blocks.input.v1')]?.suspendInput(id)||(()=>{})};document.documentElement.classList.add('editor-filling-table');trackGesture(event);fill.setPointerCapture?.(event.pointerId);return;}
  #|   const drag=event.target.closest?.('[data-grid-drag]');
  #|   if(drag&&chrome()?.contains(drag)){event.preventDefault();event.stopImmediatePropagation();axisDrag={axis:drag.dataset.gridDrag,table:drag.dataset.tableOwner,source:drag.dataset.tableTarget,target:'',after:false,x:event.clientX,y:event.clientY,pointer:event.pointerId,active:false};trackGesture(event);drag.setPointerCapture?.(event.pointerId);return;}
  #|   const insert=event.target.closest?.('[data-table-insert]');
  #|   if(insert&&owner()?.contains(insert)){insertGuide.hidden=true;event.preventDefault();event.stopImmediatePropagation();emit(insert.dataset.insertAfter==='true'?'insert-after':'insert-before',{table:insert.dataset.tableOwner,target:insert.dataset.tableTarget,axis:insert.dataset.tableInsert});return;}
  #|   const boundary=boundaryAt(event);if(boundary){beginResize(event,boundary);return;}
  #|   const axis=event.target.closest?.('[data-table-axis]'),cellHandle=event.target.closest?.('[data-table-cell-select]'),cell=event.target.closest?.('[data-table-cell]');
  #|   const shiftCell=event.shiftKey&&cell&&owner()?.dataset.gridGesture==='cells'&&cell.closest('[data-table-id]').dataset.tableId===owner().dataset.gridTable;
  #|   if((axis&&owner()?.contains(axis))||(cellHandle&&owner()?.contains(cellHandle))||shiftCell){
  #|     event.preventDefault();event.stopImmediatePropagation();owner().dataset.gridInput='true';
  #|     const source=axis||cellHandle||cell,table=source.dataset.tableOwner||cell.closest('[data-table-id]').dataset.tableId,mode=axis?axis.dataset.tableAxis:'cells';
  #|     const layout=axisLayout(source.closest('[data-table-id]'));if(mode==='table'){emit('select',{table,target:table,axis:mode,anchor_row:layout.rows[0].id,anchor_column:layout.columns[0].id,focus_row:layout.rows.at(-1).id,focus_column:layout.columns.at(-1).id});return;}const row=axis?(mode==='row'?axis.dataset.tableTarget:layout.rows[0].id):cell.dataset.cellRow,column=axis?(mode==='column'?axis.dataset.tableTarget:layout.columns[0].id):cell.dataset.cellColumn;
  #|     const extend=event.shiftKey&&owner().dataset.gridTable===table&&owner().dataset.gridGesture===mode;
  #|     selecting={table,axis:mode,cell:cellHandle?cell.dataset.tableCell:'',pointer:event.pointerId,anchor_row:extend?owner().dataset.gridAnchorRow:row,anchor_column:extend?owner().dataset.gridAnchorColumn:column,focus_row:row,focus_column:column};
  #|     emit('select',{...selecting,target:axis?.dataset.tableTarget||cell?.dataset.tableCell});selecting.target=axis?.dataset.tableTarget||cell?.dataset.tableCell;trackGesture(event);source.setPointerCapture?.(event.pointerId);return;
  #|   }
  #|   if(chrome()?.contains(event.target)){if(event.pointerType==='mouse')event.preventDefault();return;}
  #|   if(chrome())emit('outside');
  #| },{...options,capture:true});
  #| document.addEventListener('pointermove',event=>{
  #|   if(fillDrag||selecting||axisDrag){
  #|     event.preventDefault();
  #|     trackGesture(event);
  #|     if(fillDrag)paintFill(event);
  #|     else if(selecting)paintSelection(event);
  #|     else paintAxis(event.clientX,event.clientY);
  #|     return;
  #|   }
  #|   if(!resize){
  #|     if(!event.buttons){
  #|       const hoveredTable=tableHover(event);
  #|       hoverBoundary(hoveredTable?boundaryAt(event,hoveredTable):null);
  #|     }
  #|     return;
  #|   }
  #|   event.preventDefault();
  #|   const column=resize.axis==='column',delta=(column?event.clientX:event.clientY)-resize.start;
  #|   resize.moved ||= Math.abs(delta)>=2;
  #|   resize.width=Math.max(column?80:45,Math.min(1600,Math.round(resize.initial+delta)));
  #|   resize.node.style[resize.property]=resize.width+'px';
  #|   if(column){
  #|     const fixed=resize.fixed+(resize.wasFill?resize.width:resize.width-resize.initial);
  #|     const gridWidth=resize.hasFill&&!resize.wasFill?'max(100%, '+(fixed+80)+'px)':fixed+'px';
  #|     resize.block.style.setProperty('--blocks-table-grid-width',gridWidth);
  #|     const tracks=tableNodes(resize.element,'col').map(col=>col===resize.node?resize.width+'px':col.hasAttribute('data-fill-column')?'minmax(80px, 1fr)':col.style.width).join(' ');
  #|     set(resize.block,'--blocks-table-columns',tracks);
  #|   }
  #| },{...options,capture:true});
  #| document.addEventListener('dblclick',event=>{const selector=event.target.closest?.('[data-table-axis]'),state=document[Symbol.for('ourdocs.blocks.input.v1')]?.entries.get(id)?.state;if(selector?.dataset.tableAxis==='table')return;if(selector&&owner()?.contains(selector)&&!state?.readOnly&&!state?.composing){event.preventDefault();event.stopImmediatePropagation();hoverBoundary(null);emit(selector.dataset.tableAxis==='column'?'reset-fill':'reset-size',{table:selector.dataset.tableOwner,target:selector.dataset.tableTarget,axis:selector.dataset.tableAxis});return;}const hit=boundaryAt(event);if(!hit)return;event.preventDefault();event.stopImmediatePropagation();hoverBoundary(null);emit('reset-size',{table:hit.block.dataset.tableId,target:hit.target,axis:hit.axis});},{...options,capture:true});
  #| document.addEventListener('pointerup',event=>{stopGestureScroll();if(fillDrag){event.preventDefault();event.stopImmediatePropagation();paintFill(event);finishFill();return;}if(selecting){selecting=null;syncCellSelector();return;}if(axisDrag){paintAxis(event.clientX,event.clientY);const value=axisDrag;cancelAxis();if(value?.active&&value.target&&value.target!==value.source){event.preventDefault();event.stopImmediatePropagation();emit('move',{table:value.table,source:value.source,target:value.target,axis:value.axis,after:value.after});}return;}finish();},options);document.addEventListener('pointercancel',()=>{stopGestureScroll();selecting=null;finish(true);finishFill(true);cancelAxis();syncCellSelector();},options);window.addEventListener('blur',()=>{stopGestureScroll();selecting=null;hoverCell=null;touchCell=null;finish(true);finishFill(true);cancelAxis();syncCellSelector();},options);
  #| document.addEventListener('keydown',event=>{
  #|   if((event.metaKey||event.ctrlKey)&&!event.altKey&&!event.shiftKey&&event.key.toLowerCase()==='a'&&!event.isComposing){
  #|     if (event.target.closest?.('.blocks-code-controls, [data-code-resize]')) return;
  #|     const root=owner(),tools=chrome(),input=document[Symbol.for('ourdocs.blocks.input.v1')],entry=input?.entries.get(id);
  #|     if(root&&entry&&!entry.state.readOnly&&!input.composing&&!entry.inputLocks.size&&
  #|        (root===event.target||root.contains(event.target)||tools?.contains(event.target))){
  #|       const table=root.dataset.onlyTable&&[...root.children].find(el=>el.dataset.tableId===root.dataset.onlyTable),layout=table?axisLayout(table):null;
  #|       const hasGrid = layout?.rows.length && layout.columns.length;
  #|       if (hasGrid || tools || event.target !== root) {
  #|         event.preventDefault();
  #|         event.stopImmediatePropagation();
  #|         if (event.repeat || (!tools && input.selectCodeContents(id))) return;
  #|         if (hasGrid) {
  #|           root.dataset.gridInput = 'false';
  #|           const tableId = table.dataset.tableId;
  #|           emit('select', {
  #|             table:tableId, target:tableId, axis:'table',
  #|             anchor_row:layout.rows[0].id, anchor_column:layout.columns[0].id,
  #|             focus_row:layout.rows.at(-1).id, focus_column:layout.columns.at(-1).id,
  #|           });
  #|         } else {
  #|           if (tools) emit('escape');
  #|           input.selectAll(id);
  #|         }
  #|         return;
  #|       }
  #|     }
  #|   }
  #|   if(event.key==='Escape'&&selecting){stopGestureScroll();selecting=null;syncCellSelector();event.preventDefault();event.stopImmediatePropagation();emit('escape');return;}
  #|   if(event.key==='Escape'&&(fillDrag||axisDrag))stopGestureScroll();
  #|   if(fillDrag){if(event.key==='Escape'){event.preventDefault();event.stopImmediatePropagation();finishFill(true);}return;}
  #|   if(axisDrag&&event.key==='Escape'){event.preventDefault();event.stopImmediatePropagation();cancelAxis();return;}
  #|   if(resize){if(event.key==='Escape'){event.preventDefault();event.stopImmediatePropagation();finish(true);}return;}
  #|   const focusedCell=event.target===cellSelector?mountedCell:ownedCell(event.target);
  #|   if((event.target===focusedCell||event.target===cellSelector)&&focusedCell&&
  #|      !event.altKey&&!event.ctrlKey&&!event.metaKey&&!event.shiftKey&&!event.isComposing&&
  #|      (event.key==='Enter'||event.key===' ')){
  #|     const table=focusedCell.closest('[data-table-id]');
  #|     if(table.dataset.selectCellLabel&&hoverAllowed()){
  #|       event.preventDefault();event.stopImmediatePropagation();
  #|       owner().dataset.gridInput='false';
  #|       const {tableCell,cellRow,cellColumn}=focusedCell.dataset;
  #|       emit('select',{table:table.dataset.tableId,target:tableCell,axis:'cells',
  #|         anchor_row:cellRow,anchor_column:cellColumn,focus_row:cellRow,focus_column:cellColumn});
  #|       return;
  #|     }
  #|   }
  #|   const insert=event.target.closest?.('[data-table-insert]');if(insert&&owner()?.contains(insert)&&['Enter',' '].includes(event.key)){event.preventDefault();event.stopImmediatePropagation();emit(insert.dataset.insertAfter==='true'?'insert-after':'insert-before',{table:insert.dataset.tableOwner,target:insert.dataset.tableTarget,axis:insert.dataset.tableInsert});return;}
  #|   const axis=event.target.closest?.('[data-table-axis]');if(axis&&owner()?.contains(axis)&&['Enter',' ','ArrowDown'].includes(event.key)){owner().dataset.gridInput='false';event.preventDefault();event.stopImmediatePropagation();const layout=axisLayout(axis.closest('[data-table-id]'));if(axis.dataset.tableAxis==='table'){emit('select',{table:axis.dataset.tableOwner,target:axis.dataset.tableOwner,axis:'table',anchor_row:layout.rows[0].id,anchor_column:layout.columns[0].id,focus_row:layout.rows.at(-1).id,focus_column:layout.columns.at(-1).id});return;}const row=axis.dataset.tableAxis==='row'?axis.dataset.tableTarget:layout.rows[0].id,column=axis.dataset.tableAxis==='column'?axis.dataset.tableTarget:layout.columns[0].id;emit('select',{table:axis.dataset.tableOwner,target:axis.dataset.tableTarget,axis:axis.dataset.tableAxis,anchor_row:row,anchor_column:column,focus_row:row,focus_column:column});return;}
  #|   const grip=event.target.closest?.('[data-resize-column],[data-resize-row]');if(grip&&owner()?.contains(grip)){const column=grip.hasAttribute('data-resize-column'),axis=column?'column':'row',target=grip.dataset.resizeColumn||grip.dataset.resizeRow,keys=column?['ArrowLeft','ArrowRight']:['ArrowUp','ArrowDown'];if(keys.includes(event.key)||['Backspace','Delete'].includes(event.key)){event.preventDefault();event.stopImmediatePropagation();if(['Backspace','Delete'].includes(event.key))emit('reset-size',{table:grip.dataset.tableOwner,target,axis});else{const layout=axisLayout(grip.closest('[data-table-id]')),box=(column?layout.columns:layout.rows).find(value=>value.id===target),width=Math.round(column?box.width:box.height)+(event.key===keys[0]?-10:10);emit('resize',{table:grip.dataset.tableOwner,target,axis,width:Math.max(column?80:45,Math.min(1600,width))});}return;}}
  #|   if(event.key==='Escape'&&chrome()&&!chrome().querySelector('[data-menu-component]')){event.preventDefault();event.stopImmediatePropagation();emit('escape');return;}
  #|   const toolbar=chrome()?.querySelector('[data-grid-toolbar]');if(toolbar){toolbar.dataset.pointerSelection='false';if(owner())owner().dataset.gridInput='false';}
  #|   if(toolbar?.contains(event.target)&&!event.altKey&&!event.ctrlKey&&!event.metaKey&&['ArrowLeft','ArrowRight','Home','End'].includes(event.key)){event.preventDefault();event.stopImmediatePropagation();const buttons=[...toolbar.querySelectorAll('button:not(:disabled)')].filter(button=>button.getClientRects().length),index=buttons.indexOf(document.activeElement),next=event.key==='Home'?0:event.key==='End'?buttons.length-1:(index+(event.key==='ArrowLeft'?buttons.length-1:1))%buttons.length;buttons[next]?.focus({preventScroll:true});return;}
  #|   const drag=event.target.closest?.('[data-grid-drag]');if(drag&&toolbar?.contains(drag)&&event.altKey&&event.shiftKey&&['ArrowLeft','ArrowRight','ArrowUp','ArrowDown'].includes(event.key)){event.preventDefault();event.stopImmediatePropagation();const column=drag.dataset.gridDrag==='column',table=[...owner().querySelectorAll('[data-table-id]')].find(el=>el.dataset.tableId===drag.dataset.tableOwner)?.querySelector('table'),ids=column?tableNodes(table,'col').map(col=>col.dataset.tableColumn):tableNodes(table,'tr').map(row=>row.dataset.tableRow),source=drag.dataset.tableTarget,index=ids.indexOf(source),after=['ArrowRight','ArrowDown'].includes(event.key),target=ids[index+(after?1:-1)];if(target)emit('move',{table:drag.dataset.tableOwner,source,target,axis:column?'column':'row',after});return;}
  #|   if(!chrome()||chrome().querySelector('[data-menu-component]'))return;
  #|   if((event.ctrlKey||event.metaKey)&&!event.altKey&&['b','i','u','`'].includes(event.key.toLowerCase())){event.preventDefault();event.stopImmediatePropagation();emit('format:'+({b:'bold',i:'italic',u:'underline','`':'code'}[event.key.toLowerCase()]));return;}
  #|   if((event.ctrlKey||event.metaKey)&&event.shiftKey&&!event.altKey&&event.key.toLowerCase()==='x'){event.preventDefault();event.stopImmediatePropagation();emit('format:strikethrough');return;}
  #|   if(event.key==='Escape'){event.preventDefault();event.stopImmediatePropagation();emit('escape');}
  #|   else if(['Backspace','Delete'].includes(event.key)){event.preventDefault();event.stopImmediatePropagation();emit(owner()?.dataset.gridAxis==='table'?'delete':'clear');}
  #|   else if((event.ctrlKey||event.metaKey)&&['c','v'].includes(event.key.toLowerCase())){event.preventDefault();event.stopImmediatePropagation();emit(event.key.toLowerCase()==='c'?'copy':'paste');}
  #| },{...options,capture:true});
  #| return{dispose(){
  #|   stopGestureScroll();selecting=null;finish(true);finishFill(true);cancelAxis();
  #|   hoverBoundary(null);transitionHover('idle');setTouchTable(null);
  #|   abort.abort();observer.disconnect();updateSelectionGeometry(null,null);
  #|   cancelAnimationFrame(frame);cancelAnimationFrame(mountFrame);
  #|   anchor?.remove();insertGuide.remove();dropGuide.remove();boundaryGuide.remove();
  #|   hoverTable?.removeAttribute('data-table-hover');cellSelector?.remove();
  #|   for(const entry of axisGeometry.values())entry.dispose();
  #|   axisGeometry.clear();
  #|   registry.delete(id);
  #| }};
  #|}

///|
extern "js" fn detach_tables(bridge : TableBridge) -> Unit =
  #|bridge=>bridge.dispose()

///|
fn grid_fill_handle(
  state : GridControls,
  snapshot : @core.Snapshot,
  language : String,
) -> @html.Html {
  guard state.axis == "cells" &&
    snapshot.document.table(state.table) is Some(table) else {
    return @html.nothing
  }
  let (rows, columns) = table.selection_cells(state.selection)
  guard rows.length() == 1 && columns.length() == 1 else {
    return @html.nothing
  }
  @html.button(
    class="editor-grid-fill",
    attrs=@html.Attrs::build()
      .aria_label(@i18n.text(language, "editor.tableFillCells"))
      .data_set("grid-fill", "")
      .data_set("table-owner", state.table)
      .data_set("source-row", rows[0])
      .data_set("source-column", columns[0])
      .data_set("tooltip", @i18n.text(language, "editor.tableFillCells")),
    @html.nothing,
  )
}

///|
fn grid_toolbar(
  owner : String,
  id : String,
  state : GridControls,
  snapshot : @core.Snapshot,
  language : String,
  emit : @rabbita.Emit[GridMsg],
) -> @html.Html {
  guard snapshot.document.table(state.table) is Some(table) else {
    return @html.nothing
  }
  fn button(
    action : String,
    key : String,
    icon : String,
    pressed : Bool?,
  ) -> @html.Html {
    let attrs = @html.Attrs::build()
      .aria_label(@i18n.text(language, key))
      .data_set("grid-action", action)
    let attrs = if pressed is Some(value) {
      attrs.aria_pressed(value.to_string())
    } else {
      attrs
    }
    @html.button(
      class="editor-tool",
      disabled=state.clipboard_busy && (action == "copy" || action == "paste"),
      attrs=attrs.data_set("tooltip", @i18n.text(language, key)),
      on_click=emit(Action(action)),
      glyph(icon),
    )
  }
  let controls : Map[String, @html.Html] = Map([])
  if state.axis != "cells" {
    controls["drag"] = @html.button(
      class="editor-tool editor-grid-drag editor-grip-button",
      attrs=@html.Attrs::build()
        .aria_label(
          @i18n.text(
            language,
            if state.axis == "table" {
              "editor.tableDragBlock"
            } else {
              "editor.tableDragSelection"
            },
          ),
        )
        .data_set(
          if state.axis == "table" {
            "block-drag"
          } else {
            "grid-drag"
          },
          if state.axis == "table" {
            state.table
          } else {
            state.axis
          },
        )
        .data_set("editor-owner", owner)
        .data_set("table-owner", state.table)
        .data_set("table-target", state.target)
        .data_set(
          "tooltip",
          @i18n.text(
            language,
            if state.axis == "table" {
              "editor.tableDragBlock"
            } else {
              "editor.tableDragSelection"
            },
          ),
        ),
      @browser.drag_grip_icon(),
    )
  }
  controls["copy"] = clipboard_tool(
    language,
    "copy",
    state.clipboard_busy,
    emit.map(action => Action(action)),
    grid=true,
  )
  let (rows, columns) = table.selection_cells(state.selection)
  if state.clipboard is Some(fragment) &&
    table.accepts_fragment(rows, columns, fragment) {
    controls["paste"] = clipboard_tool(
      language,
      "paste",
      state.clipboard_busy,
      emit.map(action => Action(action)),
      grid=true,
    )
  }
  let runs = table.selected_runs(state.table, rows, columns)
  let marks = if runs.is_empty() {
    []
  } else {
    runs[0].marks.filter(mark => runs.all(run => run.marks.contains(mark)))
  }
  let formatting = emit.map(action => {
    Action(
      if ["bold", "italic", "underline", "strikethrough", "code"].contains(
          action,
        ) {
        "format:" + action
      } else {
        action
      },
    )
  })
  controls["inline"] = inline_format_tools(language, marks, false, formatting)
  controls["colors"] = color_split_button(
    language,
    marks,
    state.last_color,
    state.colors,
    false,
    formatting,
  )
  if state.axis == "cells" {
    if table.can_merge(rows, columns) {
      controls["merge"] = button(
        "merge",
        "editor.tableMergeCells",
        "merge-cells",
        None,
      )
    }
    if table.merges.any(region => {
        region.rows.any(row => rows.contains(row)) &&
        region.columns.any(column => columns.contains(column))
      }) {
      controls["split"] = button(
        "split",
        "editor.tableSplitCells",
        "split-cells",
        None,
      )
    }
  }
  let alignment = table.selection_alignment(state.table, rows, columns)
  controls["alignment"] = toolbar_split_button(
    @i18n.text(language, "editor.tableCellAlignment"),
    @i18n.text(language, "editor.alignCenter"),
    "align-center",
    glyph("align-center"),
    @i18n.text(language, "editor.tableCellAlignment"),
    "alignment",
    state.popup == "alignment",
    alignment == Some(Center),
    false,
    emit.map(action => Action(action)),
    touch_visual=glyph("align-center"),
    class_="editor-alignment-split",
    menu_attrs=@html.Attrs::build()
      .data_set("menu-trigger", id)
      .data_set("menu-target", "alignment"),
  )
  if state.axis == "column" && columns.length() == 1 {
    let fill = table.fill_column == Some(state.target)
    controls["fill"] = button(
      "fill",
      "editor.tableFillColumn",
      "fill-width",
      Some(fill),
    )
  }
  controls["delete"] = button(
    "delete",
    if state.axis == "table" {
      "editor.tableDelete"
    } else if state.axis == "cells" {
      "editor.tableClearCells"
    } else if state.axis == "column" {
      "editor.tableDeleteColumn"
    } else {
      "editor.tableDeleteRow"
    },
    "delete",
    None,
  )
  controls["more"] = @html.button(
    class="editor-tool",
    attrs=@html.Attrs::build()
      .aria_label(@i18n.text(language, "editor.tableMore"))
      .aria_haspopup("menu")
      .aria_expanded((state.popup == "more").to_string())
      .data_set("grid-action", "more")
      .data_set("menu-trigger", id)
      .data_set("menu-target", "more")
      .data_set("tooltip", @i18n.text(language, "editor.tableMore")),
    on_click=emit(Action("more")),
    glyph("more"),
  )
  @html.fragment([
    @html.div(
      class="editor-floating editor-grid-toolbar",
      attrs=@html.Attrs::build()
        .data_set("grid-toolbar", owner)
        .role("toolbar")
        .tabindex(-1)
        .aria_label(
          @i18n.text(
            language,
            if state.axis == "table" {
              "editor.table"
            } else if state.axis == "cells" {
              "editor.tableCells"
            } else if state.axis == "column" {
              "editor.tableColumn"
            } else {
              "editor.tableRow"
            },
          ),
        ),
      selection_control_layout(controls),
    ),
    if state.clipboard_error {
      @html.p(
        class="editor-grid-clipboard-error",
        attrs=@html.Attrs::build().role("alert"),
        @i18n.text(language, "editor.tableClipboardFailed"),
      )
    } else {
      @html.nothing
    },
  ])
}

///|
fn grid_colors(
  state : GridControls,
  snapshot : @core.Snapshot,
  language : String,
  emit : @rabbita.Emit[GridMsg],
) -> @html.Html {
  guard snapshot.document.table(state.table) is Some(table) else {
    return @html.nothing
  }
  let (rows, columns) = table.selection_cells(state.selection)
  let runs = table.selected_runs(state.table, rows, columns)
  let marks = if runs.is_empty() {
    []
  } else {
    runs[0].marks.filter(mark => runs.all(run => run.marks.contains(mark)))
  }
  color_palette(
    language,
    marks,
    runs,
    emit.map(action => Action(action)),
    attrs=@html.Attrs::build().data_set("grid-colors", ""),
    class_="editor-grid-colors",
  )
}
