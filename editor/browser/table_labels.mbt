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
/// Editor ownership keeps native anchors independent across shared replicas.
fn table_anchor(owner : String, table : String, part : String) -> String {
  let encoded = []
  for ch in owner + "|" + table {
    encoded.push(ch.to_int().to_string())
  }
  "--table-" + encoded.join("-") + "-" + part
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
    title=label,
    attrs=@html.Attrs::build()
      .contenteditable("false")
      .aria_label(label)
      .data_set("table-insert", axis)
      .data_set("hover-affordance", "")
      .data_set("table-owner", table)
      .data_set("table-target", target)
      .style("--axis-anchor", anchor)
      .data_set("insert-first", first.to_string())
      .data_set("insert-after", after.to_string()),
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
  labels : TableLabels,
) -> @html.Html {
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
  let controls = []
  controls.push(
    @html.button(
      class="blocks-table-corner-select",
      title=labels.select_table,
      attrs=@html.Attrs::build()
        .contenteditable("false")
        .aria_label(labels.select_table)
        .aria_pressed("false")
        .data_set("table-axis", "table")
        .data_set("hover-affordance", "")
        .data_set("table-owner", table)
        .data_set("table-target", table),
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
    ),
  )
  for index, column in data.columns {
    controls.push(
      @html.button(
        class="blocks-table-column-select",
        title=labels.column,
        attrs=@html.Attrs::build()
          .contenteditable("false")
          .aria_label(labels.column + " " + (index + 1).to_string())
          .data_set("table-axis", "column")
          .style("--axis-anchor", table_anchor(owner, table, "column-\{index}"))
          .data_set("hover-affordance", "")
          .data_set("table-owner", table)
          .data_set("table-target", column.id),
        @html.text((index + 1).to_string()),
      ),
    )
    controls.push(
      @html.span(
        class="blocks-table-resize",
        attrs=@html.Attrs::build()
          .role("separator")
          .tabindex(0)
          .aria_label(labels.resize + " " + (index + 1).to_string())
          .aria_orientation("vertical")
          .data_set("resize-column", column.id)
          .style("--axis-anchor", table_anchor(owner, table, "column-\{index}"))
          .data_set("hover-affordance", "")
          .data_set("table-owner", table)
          .contenteditable("false"),
        @html.nothing,
      ),
    )
    controls.push(
      table_insert_button(
        table,
        column.id,
        "column",
        false,
        labels.insert_column,
        table_anchor(owner, table, "column-\{index}"),
        first=index == 0,
      ),
    )
    if index == data.columns.length() - 1 {
      controls.push(
        table_insert_button(
          table,
          column.id,
          "column",
          true,
          labels.insert_column,
          table_anchor(owner, table, "column-\{index}"),
        ),
      )
    }
  }
  for index, row in data.rows {
    controls.push(
      @html.span(
        class="blocks-table-resize blocks-table-resize-row",
        attrs=@html.Attrs::build()
          .role("separator")
          .tabindex(0)
          .aria_label(labels.resize_row + " " + (index + 1).to_string())
          .aria_orientation("horizontal")
          .data_set("resize-row", row)
          .style("--axis-anchor", table_anchor(owner, table, "row-\{index}"))
          .data_set("hover-affordance", "")
          .data_set("table-owner", table)
          .contenteditable("false"),
        @html.nothing,
      ),
    )
    controls.push(
      @html.button(
        class="blocks-table-row-select",
        title=labels.row,
        attrs=@html.Attrs::build()
          .contenteditable("false")
          .aria_label(labels.row + " " + (index + 1).to_string())
          .data_set("table-axis", "row")
          .style("--axis-anchor", table_anchor(owner, table, "row-\{index}"))
          .data_set("hover-affordance", "")
          .data_set("table-owner", table)
          .data_set("table-target", row),
        @html.text((index + 1).to_string()),
      ),
    )
    controls.push(
      table_insert_button(
        table,
        row,
        "row",
        false,
        labels.insert_row,
        table_anchor(owner, table, "row-\{index}"),
        first=index == 0,
      ),
    )
    if index == data.rows.length() - 1 {
      controls.push(
        table_insert_button(
          table,
          row,
          "row",
          true,
          labels.insert_row,
          table_anchor(owner, table, "row-\{index}"),
        ),
      )
    }
  }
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
