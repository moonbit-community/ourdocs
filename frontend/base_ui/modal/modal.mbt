///|
/// Keep the dialog mounted. The browser owns its open state and focus lifecycle.
pub fn view(
  id : String,
  children : Array[@html.Html],
  class~ : String = "",
  attrs~ : @html.Attrs = @html.Attrs::build(),
  on_close~ : @cmd.Cmd = @cmd.none,
  on_cancel? : @cmd.Cmd,
  dismissible~ : Bool = true,
  light_dismiss~ : Bool = false,
  fallback_focus~ : String = "",
) -> @html.Html {
  let closedby = if !dismissible {
    Some("none")
  } else if light_dismiss {
    Some("any")
  } else {
    None
  }
  let cancel = if dismissible { on_cancel } else { Some(@cmd.none) }
  @html.dialog(
    id~,
    class=if class.is_empty() { "ui-modal" } else { "ui-modal " + class },
    attrs~,
    closedby?,
    on_cancel?=cancel,
    on_close=@cmd.Emit(_ => {
      if finish_close(id, fallback_focus) {
        on_close
      } else {
        @cmd.none
      }
    }),
    children,
  )
}

///|
let bottom_sheet_class : String = "ui-bottom-sheet"

///|
/// A bottom sheet shares the modal lifecycle and the workspace sheet styles.
pub fn bottom_sheet(
  id : String,
  children : Array[@html.Html],
  class~ : String,
  attrs~ : @html.Attrs,
  on_close~ : @cmd.Cmd = @cmd.none,
  on_cancel? : @cmd.Cmd,
  light_dismiss~ : Bool = true,
  fallback_focus~ : String = "",
) -> @html.Html {
  view(
    id,
    class=bottom_sheet_class + " " + class,
    attrs~,
    on_close~,
    on_cancel?,
    light_dismiss~,
    fallback_focus~,
    children,
  )
}

///|
/// Use the close event to clear the confirmation state after dismissal.
pub fn confirm(
  id : String,
  title : String,
  description : String,
  cancel_label : String,
  confirm_label : String,
  cancel : @cmd.Cmd,
  accept : @cmd.Cmd,
  busy~ : Bool = false,
  error~ : @html.Html = @html.nothing,
  fallback_focus~ : String = "",
) -> @html.Html {
  view(
    id,
    class="ui-modal-confirm",
    attrs=@html.Attrs::build()
      .aria_labelledby(id + "-heading")
      .aria_describedby(id + "-description")
      .aria_busy(busy.to_string()),
    on_close=cancel,
    dismissible=!busy,
    fallback_focus~,
    [
      @html.h2(id=id + "-heading", title),
      @html.p(id=id + "-description", description),
      error,
      @html.form(method_="dialog", class="ui-modal-actions", [
        @html.button(
          type_="submit",
          class="secondary-button",
          disabled=busy,
          attrs=@html.Attrs::build().autofocus(true),
          cancel_label,
        ),
        @html.button(
          type_="button",
          class="danger-button",
          disabled=busy,
          on_click=accept,
          confirm_label,
        ),
      ]),
    ],
  )
}

///|
pub fn show(id : String, opener~ : String = "") -> @cmd.Cmd {
  @cmd.custom_cmd(_ => set_open(id, true, opener~), kind=@cmd.after_render)
}

///|
pub fn close(id : String) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => set_open(id, false), kind=@cmd.after_render)
}

///|
/// Synchronize after rendering, or switch an open dialog between display modes.
pub fn set_open(
  id : String,
  open : Bool,
  modal~ : Bool = true,
  opener~ : String = "",
  preserve_focus~ : Bool = false,
  before_open~ : () -> Unit = () => (),
) -> Unit {
  sync_dialog(id, open, modal, opener, preserve_focus, before_open)
}

///|
extern "js" fn sync_dialog(
  id : String,
  open : Bool,
  modal : Bool,
  opener : String,
  preserve_focus : Bool,
  before_open : () -> Unit,
) -> Unit =
  #|(id, open, modal, opener, preserveFocus, beforeOpen) => {
  #|  const dialog = document.getElementById(id);
  #|  if (!(dialog instanceof HTMLDialogElement)) return;
  #|  if (!open) {
  #|    if (dialog.open) dialog.close();
  #|    return;
  #|  }
  #|  const switching = dialog.open;
  #|  if (switching && dialog.matches(':modal') === modal) return;
  #|  const active = document.activeElement;
  #|  if (switching) dialog.close();
  #|  else {
  #|    if (opener) document.getElementById(opener)?.focus({ preventScroll: true });
  #|    beforeOpen();
  #|  }
  #|  const bound = Symbol.for('ourdocs.modal.backdrop');
  #|  if (dialog.getAttribute('closedby') === 'any' && !('closedBy' in dialog) && !dialog[bound]) {
  #|    dialog[bound] = true;
  #|    let pointer = null;
  #|    const outside = event => {
  #|      const { top, bottom, left, right } = dialog.getBoundingClientRect();
  #|      return event.target === dialog &&
  #|        (event.clientX < left || event.clientX > right || event.clientY < top || event.clientY > bottom);
  #|    };
  #|    dialog.addEventListener('pointerdown', event => {
  #|      pointer = event.isPrimary && event.button === 0 && outside(event) ? event.pointerId : null;
  #|    });
  #|    dialog.addEventListener('pointercancel', () => { pointer = null; });
  #|    dialog.addEventListener('close', () => { pointer = null; });
  #|    dialog.addEventListener('pointerup', event => {
  #|      const dismiss = pointer === event.pointerId && outside(event);
  #|      pointer = null;
  #|      if (dismiss && dialog.matches(':modal') && dialog.getAttribute('closedby') === 'any') dialog.close();
  #|    });
  #|  }
  #|  dialog.returnValue = '';
  #|  if (modal) dialog.showModal();
  #|  else dialog.show();
  #|  if ((switching && dialog.contains(active)) || (preserveFocus && !modal)) {
  #|    active?.focus({ preventScroll: true });
  #|  }
  #|}

///|
extern "js" fn finish_close(id : String, fallback_focus : String) -> Bool =
  #|(id, fallback) => {
  #|  const dialog = document.getElementById(id);
  #|  if (!dialog || dialog.open) return false;
  #|  if (fallback && (document.activeElement === document.body || dialog.contains(document.activeElement))) {
  #|    document.getElementById(fallback)?.focus({ preventScroll: true });
  #|  }
  #|  return true;
  #|}
