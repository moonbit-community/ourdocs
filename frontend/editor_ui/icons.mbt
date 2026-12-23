///|
fn glyph(name : String) -> @html.Html {
  let path = match name {
    "underline" => "M6 4v7a6 6 0 0 0 12 0V4 M4 21h16"
    "strikethrough" =>
      "M17 7c0-2-2-3-5-3-3 0-5 1-5 4 0 1 .4 2 1.5 2.5 M15.5 14c1 .6 1.5 1.5 1.5 3 0 2-2 3-5 3-3 0-5-1-5-3 M4 12h16"
    "text-color" => "m5 19 7-14 7 14 M8 13h8"
    "color-clear" => "M4 20 20 4"
    "up" => "m6 14 6-6 6 6"
    "right" => "m10 6 6 6-6 6"
    "left" => "m14 6-6 6 6 6"
    "down" => "m6 10 6 6 6-6"
    "plus" => "M12 5v14 M5 12h14"
    "paragraph" => "M5 6h14 M12 6v14 M8 20h8"
    "table" => "M3 4h18v16H3z M3 9h18 M9 4v16 M15 4v16 M3 15h18"
    "table-header-row" =>
      "M3 4h18v16H3z M3 6h18 M3 8h18 M3 10h18 M9 10v10 M15 10v10 M3 15h18"
    "table-header-column" =>
      "M3 4h18v16H3z M5 4v16 M7 4v16 M9 4v16 M9 9h12 M9 15h12 M15 4v16"
    "image" => "M3 3h18v18H3z M3 17l5-5 4 4 3-3 6 6 M8 8h.01"
    "attachment" =>
      "M8 13l6-6a2.5 2.5 0 0 1 3.5 3.5l-8 8a4 4 0 0 1-5.7-5.7l8-8a5.5 5.5 0 0 1 7.8 7.8l-8 8"
    "align-left" => "M4 5h16 M4 10h10 M4 15h16 M4 20h10"
    "align-center" => "M4 5h16 M7 10h10 M4 15h16 M7 20h10"
    "align-right" => "M4 5h16 M10 10h10 M4 15h16 M10 20h10"
    "align-top" => "M4 4h16 M12 20V8 M7 13l5-5 5 5"
    "align-middle" => "M4 12h16 M12 2v7 M8 5l4 4 4-4 M12 22v-7 M8 19l4-4 4 4"
    "align-bottom" => "M4 20h16 M12 4v12 M7 11l5 5 5-5"
    "merge-cells" =>
      "M3 4h18v16H3z M3 12h5 M16 12h5 M8 9l3 3-3 3 M16 9l-3 3 3 3"
    "split-cells" => "M3 4h18v16H3z M12 4v16 M9 9l-3 3 3 3 M15 9l3 3-3 3"
    "check" => "m5 12 4 4L19 6"
    "todo-list" => "M3 4h18v16H3z M7 12l3 3 7-7"
    "fill-width" => "M3 5v14 M21 5v14 M6 12h12 M9 9l-3 3 3 3 M15 9l3 3-3 3"
    "fixed-width" => "M6 5v14 M18 5v14 M10 12h4"
    "more" => "M5 12h.01 M12 12h.01 M19 12h.01"
    "divider" => "M3 12h18"
    "code-block" => "m8 7-5 5 5 5 M16 7l5 5-5 5 M14 4l-4 16"
    "mermaid" => "M9 3h6v5H9z M3 16h6v5H3z M15 16h6v5h-6z M12 8v4M6 16v-4h12v4"
    "mermaid-split" =>
      "M3 5h18v14H3z M12 5v14 M6 9h3 M6 12h3 M6 15h3 M15 9h3v6h-3z"
    "math" => "M19 5H8l7 7-7 7h11"
    "bulleted-list" => "M8 6h13 M8 12h13 M8 18h13 M3 6h.01 M3 12h.01 M3 18h.01"
    "numbered-list" =>
      "M9 6h12 M9 12h12 M9 18h12 M3 4h1v5 M2 13c0-2 4-2 4 0 0 2-4 3-4 5h4"
    "heading1" => "M4 5v14 M14 5v14 M4 12h10 M18 8l2-2v13"
    "heading2" => "M3 5v14 M12 5v14 M3 12h9 M16 8c0-4 6-4 6 0 0 3-6 4-6 8h6"
    "heading4" => "M3 5v14 M12 5v14 M3 12h9 M20 6l-4 8h6 M20 11v8"
    "heading3" => "M3 5v14 M12 5v14 M3 12h9 M16 6h5l-3 5c5-1 5 7-1 7"
    "quote" =>
      "M5 7h5v6H5v-6 M14 7h5v6h-5v-6 M10 13c0 4-2 5-4 5 M19 13c0 4-2 5-4 5"
    "link" =>
      "M10 13a5 5 0 0 0 7 0l3-3a5 5 0 0 0-7-7l-2 2 M14 11a5 5 0 0 0-7 0l-3 3a5 5 0 0 0 7 7l2-2"
    "mention" =>
      "M16 8v5a2 2 0 0 0 4 0v-1a8 8 0 1 0-4 7 M16 12a4 4 0 1 1-8 0 4 4 0 0 1 8 0Z"
    "emoji" =>
      "M22 12a10 10 0 1 1-20 0 10 10 0 0 1 20 0Z M8 14s1.5 2 4 2 4-2 4-2 M9 9h.01 M15 9h.01"
    "calendar" =>
      "M8 2v4 M16 2v4 M3 10h18 M5 4h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2Z"
    "clock" => "M22 12a10 10 0 1 1-20 0 10 10 0 0 1 20 0Z M12 6v6l4 2"
    "edit-link" => "m16 3 5 5 M4 20l4-1 12-12a2.1 2.1 0 1 0-3-3L5 16l-1 4z"
    "unlink" =>
      "m9 15 3 3m0-12 3 3M5 13l-2 2a4 4 0 0 0 6 6l2-2m2-14 2-2a4 4 0 0 1 6 6l-2 2M3 3l18 18"
    "cut" =>
      "M6 3a3 3 0 1 0 0 6 3 3 0 0 0 0-6 M6 15a3 3 0 1 0 0 6 3 3 0 0 0 0-6 M8 8l13 12 M8 16 21 3"
    "paste" => "M9 3h6v4H9z M8 5H5v16h14V5h-3 M8 11h8 M8 15h8"
    "copy" => "M9 9h11v11H9z M5 15H3V3h12v2"
    "delete" => "M4 6h16 M9 6V3h6v3 M6 6l1 15h10l1-15 M10 10v7 M14 10v7"
    "close" => "m6 6 12 12 M18 6 6 18"
    "keyboard" =>
      "M3 6h18v12H3z M6 10h.01 M10 10h.01 M14 10h.01 M18 10h.01 M7 14h.01 M11 14h.01 M15 14h2"
    "undo" => "M9 14 4 9l5-5 M4 9h10a6 6 0 0 1 0 12h-2"
    "redo" => "m15 14 5-5-5-5 M20 9H10a6 6 0 0 0 0 12h2"
    "indent" => "M4 5h16 M4 19h16 M4 12h5 M9 9l3 3-3 3 M16 9v6"
    "outdent" => "M4 5h16 M4 19h16 M4 12h5 M12 9l-3 3 3 3 M16 9v6"
    "comment" =>
      "M5 4h14a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H9l-5 4v-4a2 2 0 0 1-1-2V6a2 2 0 0 1 2-2Z M8 9h8 M8 13h5"
    _ => "m8 10 4 4 4-4"
  }
  @html.span(
    class="editor-glyph",
    attrs=@html.Attrs::build().aria_hidden("true"),
    @svg.svg(
      view_box="0 0 24 24",
      width=18,
      height=18,
      attrs=@svg.Attrs::build()
        .fill("none")
        .stroke("currentColor")
        .stroke_width("1.6")
        .stroke_linecap("round")
        .stroke_linejoin("round"),
      [@svg.path(d=path)],
    ),
  )
}
