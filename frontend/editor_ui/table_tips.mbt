///|
fn table_tips_view(
  id : String,
  language : @rabbita.Val[String],
  active : @rabbita.Val[Bool],
) -> @rabbita.Val[@html.Html] {
  @tips.view(
    id,
    language.map(language => {
      [
        "editor.tableTipSelect", "editor.tableTipResize", "editor.tableTipReset",
        "editor.tableTipSubmit", "editor.tableTipMerge", "editor.tableTipFill",
      ].map(key => {
        if key == "editor.tableTipSubmit" {
          @html.fragment([
            @kbd.shortcut("Enter", primary=true),
            @html.text(@i18n.text(language, "editor.tableTipSubmitNext")),
            @kbd.shortcut("Tab"),
            @html.text(@i18n.text(language, "editor.tableTipSubmitExit")),
          ])
        } else if key == "editor.tableTipSelect" {
          @html.fragment([
            @html.text(@i18n.text(language, "editor.tableTipSelectDrag")),
            @kbd.shortcut("Click", shift=true),
            @html.text(@i18n.text(language, "editor.tableTipSelectExtend")),
          ])
        } else {
          @html.text(@i18n.text(language, key))
        }
      })
    }),
    active,
    language.map(language => @i18n.text(language, "editor.previousTip")),
    language.map(language => {
      (
        @i18n.text(language, "editor.copyTip"),
        @i18n.text(language, "editor.tipCopied"),
        @i18n.text(language, "editor.clipboardFailed"),
      )
    }),
  )
}
