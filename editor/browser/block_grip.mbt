///|
/// The same decorative grip is used in block handles and selection toolbars.
pub fn drag_grip_icon() -> @html.Html {
  @html.span(
    class="editor-glyph blocks-drag-grip-icon",
    attrs=@html.Attrs::build().aria_hidden("true"),
    @svg.svg(
      view_box="0 0 24 24",
      width=18,
      height=18,
      attrs=@svg.Attrs::build()
        .fill("none")
        .stroke("currentColor")
        .stroke_width("1.6")
        .stroke_linecap("round"),
      [
        @svg.path(
          d="M9 5h.01 M15 5h.01 M9 12h.01 M15 12h.01 M9 19h.01 M15 19h.01",
        ),
      ],
    ),
  )
}
