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
}

///|
pub extend TableLabels with Eq::{equal, not_equal}

///|
fn table_insert_button(
  table : String,
  target : String,
  axis : String,
  after : Bool,
  label : String,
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
  table : String,
  data : @core.TableData,
  labels : TableLabels,
) -> @html.Html {
  let controls = [
    ..["column", "row", "corner"].map(zone => {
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
  for index, column in data.columns {
    controls.push(
      @html.button(
        class="blocks-table-column-select",
        title=labels.column,
        attrs=@html.Attrs::build()
          .contenteditable("false")
          .aria_label(labels.column + " " + (index + 1).to_string())
          .data_set("table-axis", "column")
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
          .data_set("hover-affordance", "")
          .data_set("table-owner", table)
          .data_set("table-target", row),
        @html.text((index + 1).to_string()),
      ),
    )
    controls.push(
      table_insert_button(table, row, "row", false, labels.insert_row),
    )
    if index == data.rows.length() - 1 {
      controls.push(
        table_insert_button(table, row, "row", true, labels.insert_row),
      )
    }
  }
  @html.div(
    class="blocks-table-axis-controls",
    attrs=@html.Attrs::build()
      .contenteditable("false")
      .data_set("table-axis-controls", table),
    controls,
  )
}
