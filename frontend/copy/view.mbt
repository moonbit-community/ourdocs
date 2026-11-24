///|
/// Render a text or icon button for copying to the clipboard.
pub fn view(
  label : String,
  copy : @cmd.Cmd,
  class~ : String = "",
  attrs~ : @html.Attrs = @html.Attrs::build(),
  icon_size? : Int32,
  disabled~ : Bool = false,
) -> @html.Html {
  let attrs = if icon_size is Some(_) {
    attrs.aria_label(label).data_set("tooltip", label)
  } else {
    attrs
  }
  @html.button(
    type_="button",
    class~,
    attrs~,
    disabled~,
    on_click=copy,
    match icon_size {
      Some(size) =>
        @html.span(
          class="ui-copy-icon",
          attrs=@html.Attrs::build().aria_hidden("true"),
          @svg.svg(
            width=size,
            height=size,
            view_box="0 0 24 24",
            attrs=@svg.Attrs::build()
              .fill("none")
              .stroke("currentColor")
              .stroke_width("1.6")
              .stroke_linecap("round")
              .stroke_linejoin("round"),
            [@svg.path(d="M9 9h11v11H9z M5 15H3V3h12v2")],
          ),
        )
      None => @html.text(label)
    },
  )
}

///|
/// Read the source at activation and report the result of the clipboard write.
pub fn text(
  read : () -> String?,
  copied : String,
  failed : String,
  manual_input~ : String = "",
  dialog~ : String = "",
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    guard read() is Some(source) else { return }
    @browser.copy_text(source, ok => {
      if !ok && !manual_input.is_empty() {
        select_input(manual_input, source)
      }
      scheduler.add(
        feedback(ok, copied, failed~, scope=modal_toast_scope(dialog)),
      )
    })
  })
}

///|
/// Use the same success feedback for plain text and structured clipboard data.
pub fn feedback(
  ok : Bool,
  copied : String,
  failed~ : String = "",
  scope~ : String = "",
) -> @cmd.Cmd {
  if ok {
    @toast.show("clipboard:copy", copied, tone=Success, scope~)
  } else if !failed.is_empty() {
    @toast.show("clipboard:copy", failed, tone=Error, scope~)
  } else {
    @cmd.none
  }
}

///|
extern "js" fn modal_toast_scope(dialog : String) -> String =
  #|id => document.getElementById(id)?.matches(':modal') ? id : ''

///|
extern "js" fn select_input(id : String, source : String) -> Unit =
  #|(id, source) => {
  #|  const input = document.getElementById(id);
  #|  if (!input?.getClientRects().length || input.value !== source) return;
  #|  input.focus({ preventScroll: true });
  #|  input.select();
  #|}
