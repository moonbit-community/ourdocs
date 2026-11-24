///|
pub fn code_copy_button(button : @browser.CodeCopyButton) -> @html.Html {
  @copy.view(
    button.label,
    @copy.text(button.source, button.feedback.copied, button.feedback.failed),
    class="blocks-code-icon-button",
    attrs=@html.Attrs::build().data_set("copy-code", button.block),
    icon_size=18,
  )
}
