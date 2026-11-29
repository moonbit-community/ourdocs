///|
#derive(Eq)
pub(all) struct TableLabels {
  table : String
  row : String
  column : String
  resize : String
  resize_row : String
  insert_row : String
  insert_column : String
  cell : String
  select_table : String
}

///|
pub extend TableLabels with Eq::{equal, not_equal}

///|
#derive(Eq)
priv struct TableChromeLabels {
  selectors : TableLabels
  block_actions : String
  fill_column : String
}

///|
/// Editor ownership keeps native anchors independent across shared replicas.
fn table_anchor(owner : String, table : String, part : String) -> String {
  let encoded = []
  for ch in owner + "|" + table + "|" + part {
    encoded.push(ch.to_int().to_string())
  }
  "--table-" + encoded.join("-")
}

///|
fn table_insert_button(
  table : String,
  target : String,
  axis : String,
  after : Bool,
  label : String,
  anchor : String,
  first~ : Bool = false,
) -> @html.Html {
  @html.button(
    class="blocks-table-insert",
    attrs=@html.Attrs::build()
      .contenteditable("false")
      .aria_label(label)
      .data_set("table-insert", axis)
      .data_set("hover-affordance", "")
      .data_set("table-owner", table)
      .data_set("table-target", target)
      .style("--axis-anchor", anchor)
      .data_set("insert-first", first.to_string())
      .data_set("insert-after", after.to_string())
      .data_set("tooltip", label),
    @html.span(
      class="blocks-table-insert-icon",
      @svg.svg(
        view_box="0 0 24 24",
        width=16,
        height=16,
        attrs=@svg.Attrs::build()
          .fill("none")
          .stroke("currentColor")
          .stroke_width("2"),
        [@svg.path(d="M5 12h14 M12 5v14")],
      ),
    ),
  )
}

///|
/// Axis controls belong to the table grid, independently of merged cell content.
fn table_axis_controls(
  owner : String,
  table : String,
  data : @core.TableData,
  chrome : TableChromeLabels,
) -> @html.Html {
  let { selectors: labels, block_actions, fill_column, } = chrome
  let zones = [
    ..["column", "row"].map(zone => {
      @html.span(
        class="blocks-table-handle-zone",
        attrs=@html.Attrs::build()
          .aria_hidden("true")
          .contenteditable("false")
          .data_set("table-handle-zone", zone)
          .data_set("table-owner", table),
        @html.nothing,
      )
    }),
  ]
  let controls : Map[String, @html.Html] = Map([])
  let columns : Map[String, @html.Html] = Map([])
  if !block_actions.is_empty() {
    controls["block-handle"] = @html.button(
      class="blocks-table-block-handle",
      attrs=@html.Attrs::build()
        .contenteditable("false")
        .aria_label(block_actions)
        .aria_haspopup("menu")
        .aria_expanded("false")
        .aria_keyshortcuts("Alt+Shift+ArrowUp Alt+Shift+ArrowDown")
        .data_set("table-block-handle", "")
        .data_set("block-drag", table)
        .data_set("editor-owner", owner)
        .data_set("block-type", "table")
        .data_set("menu-trigger", "\{owner}-commands")
        .data_set("menu-open-on", "click")
        .data_set("menu-target", table)
        .data_set("hover-affordance", "")
        .data_set("tooltip", block_actions),
      @svg.svg(
        view_box="0 0 24 24",
        width=16,
        height=16,
        attrs=@svg.Attrs::build()
          .fill("none")
          .stroke("currentColor")
          .stroke_width("2.5")
          .stroke_linecap("round"),
        [
          @svg.path(
            d="M9 5h.01 M15 5h.01 M9 12h.01 M15 12h.01 M9 19h.01 M15 19h.01",
          ),
        ],
      ),
    )
  }
  controls["corner"] = @html.button(
    class="blocks-table-corner-select",
    attrs=@html.Attrs::build()
      .contenteditable("false")
      .aria_label(labels.select_table)
      .aria_pressed("false")
      .data_set("table-axis", "table")
      .data_set("hover-affordance", "")
      .data_set("table-owner", table)
      .data_set("table-target", table)
      .data_set("tooltip", labels.select_table),
    @svg.svg(
      view_box="0 0 24 24",
      width=14,
      height=14,
      attrs=@svg.Attrs::build()
        .fill("none")
        .stroke("currentColor")
        .stroke_width("1.6"),
      [@svg.path(d="M3 4h18v16H3z M3 9h18 M9 4v16 M15 4v16 M3 15h18")],
    ),
  )
  for index, column in data.columns {
    let is_fill = data.fill_column == Some(column.id)
    let attrs = @html.Attrs::build()
      .contenteditable("false")
      .aria_label(labels.column + " " + (index + 1).to_string())
      .data_set("table-axis", "column")
      .style("--axis-anchor", table_anchor(owner, table, "column:" + column.id))
      .data_set("hover-affordance", "")
      .data_set("table-owner", table)
      .data_set("table-target", column.id)
      .data_set("tooltip", if is_fill { fill_column } else { labels.column })
    columns["column:select:" + column.id] = @html.button(
      class="blocks-table-column-select",
      attrs=if is_fill { attrs.aria_description(fill_column) } else { attrs },
      [
        @html.text((index + 1).to_string()),
        if is_fill {
          @html.span(
            class="blocks-table-column-fill-arrows",
            attrs=@html.Attrs::build().aria_hidden("true"),
            [@html.span("←"), @html.span("→")],
          )
        } else {
          @html.nothing
        },
      ],
    )
    controls["column:resize:" + column.id] = @html.span(
      class="blocks-table-resize",
      attrs=@html.Attrs::build()
        .role("separator")
        .tabindex(0)
        .aria_label(labels.resize + " " + (index + 1).to_string())
        .aria_orientation("vertical")
        .data_set("resize-column", column.id)
        .style(
          "--axis-anchor",
          table_anchor(owner, table, "column:" + column.id),
        )
        .data_set("hover-affordance", "")
        .data_set("table-owner", table)
        .contenteditable("false"),
      @html.nothing,
    )
    controls["column:before:" + column.id] = table_insert_button(
      table,
      column.id,
      "column",
      false,
      labels.insert_column,
      table_anchor(owner, table, "column:" + column.id),
      first=index == 0,
    )
    if index == data.columns.length() - 1 {
      controls["column:after:" + column.id] = table_insert_button(
        table,
        column.id,
        "column",
        true,
        labels.insert_column,
        table_anchor(owner, table, "column:" + column.id),
      )
    }
  }
  for index, row in data.rows {
    controls["row:resize:" + row] = @html.span(
      class="blocks-table-resize blocks-table-resize-row",
      attrs=@html.Attrs::build()
        .role("separator")
        .tabindex(0)
        .aria_label(labels.resize_row + " " + (index + 1).to_string())
        .aria_orientation("horizontal")
        .data_set("resize-row", row)
        .style("--axis-anchor", table_anchor(owner, table, "row:" + row))
        .data_set("hover-affordance", "")
        .data_set("table-owner", table)
        .contenteditable("false"),
      @html.nothing,
    )
    controls["row:select:" + row] = @html.button(
      class="blocks-table-row-select",
      attrs=@html.Attrs::build()
        .contenteditable("false")
        .aria_label(labels.row + " " + (index + 1).to_string())
        .data_set("table-axis", "row")
        .style("--axis-anchor", table_anchor(owner, table, "row:" + row))
        .data_set("hover-affordance", "")
        .data_set("table-owner", table)
        .data_set("table-target", row)
        .data_set("tooltip", labels.row),
      @html.text((index + 1).to_string()),
    )
    controls["row:before:" + row] = table_insert_button(
      table,
      row,
      "row",
      false,
      labels.insert_row,
      table_anchor(owner, table, "row:" + row),
      first=index == 0,
    )
    if index == data.rows.length() - 1 {
      controls["row:after:" + row] = table_insert_button(
        table,
        row,
        "row",
        true,
        labels.insert_row,
        table_anchor(owner, table, "row:" + row),
      )
    }
  }
  controls["column-selectors"] = @html.div(
    class="blocks-table-column-selectors",
    attrs=@html.Attrs::build().data_set("table-column-selectors", table),
    columns,
  )
  @html.fragment([
    @html.div(
      class="blocks-table-hover-zones",
      attrs=@html.Attrs::build()
        .contenteditable("false")
        .style("--table-anchor", table_anchor(owner, table, "grid"))
        .style("--viewport-anchor", table_anchor(owner, table, "viewport"))
        .data_set("block-hover-zone", table)
        .data_set("table-hover-zones", table),
      zones,
    ),
    @html.div(
      class="blocks-table-axis-controls",
      attrs=@html.Attrs::build()
        .contenteditable("false")
        .style("--table-anchor", table_anchor(owner, table, "grid"))
        .style("--viewport-anchor", table_anchor(owner, table, "viewport"))
        .data_set("block-hover-zone", table)
        .data_set("table-axis-controls", table),
      controls,
    ),
    @html.div(
      class="blocks-table-guide-layer",
      attrs=@html.Attrs::build()
        .aria_hidden("true")
        .contenteditable("false")
        .style("--table-anchor", table_anchor(owner, table, "grid"))
        .style("--viewport-anchor", table_anchor(owner, table, "viewport"))
        .data_set("table-guide-layer", table),
      @html.nothing,
    ),
  ])
}
