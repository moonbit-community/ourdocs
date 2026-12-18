///|
#external
pub type PopupSheetElement

///|
/// Non-modal sheets let editor suggestions retain the document's input focus.
pub fn sync_popup_sheet(
  element : PopupSheetElement,
  kind : String,
  open : Bool,
) -> Unit {
  sync_sheet_surface(element, kind, open, bottom_sheet_class)
}

///|
extern "js" fn sync_sheet_surface(
  element : PopupSheetElement,
  kind : String,
  open : Bool,
  sheet_class : String,
) -> Unit =
  #|(element, kind, open, sheetClass) => {
  #|  const attribute = 'data-' + kind + '-sheet';
  #|  if (!open) {
  #|    if (!element.hasAttribute(attribute)) return;
  #|    if (element.matches(':popover-open')) element.hidePopover();
  #|    element.removeAttribute(attribute);
  #|    element.classList.remove(sheetClass);
  #|    return;
  #|  }
  #|  const viewport = window.visualViewport;
  #|  const bottom = viewport ? Math.max(0, innerHeight - viewport.offsetTop - viewport.height) : 0;
  #|  const height = viewport?.height ?? innerHeight;
  #|  element.style.setProperty('--ui-sheet-bottom', bottom + 'px');
  #|  element.style.setProperty('--ui-sheet-max-height', Math.min(height * 0.65, 520) + 'px');
  #|  if (bottom > 0) element.style.setProperty('--ui-sheet-safe-bottom', '0px');
  #|  else element.style.removeProperty('--ui-sheet-safe-bottom');
  #|  element.setAttribute(attribute, '');
  #|  element.classList.add(sheetClass);
  #|  if (typeof element.showPopover === 'function' && !element.matches(':popover-open')) {
  #|    if (!element.hasAttribute('popover')) element.setAttribute('popover', 'manual');
  #|    element.showPopover();
  #|  }
  #|}
