///|
/// Copy exact text. The compatibility path restores focus and native selection.
pub extern "js" fn copy_text(text : String, done : (Bool) -> Unit) -> Unit =
  #|(text, done) => {
  #|  const fallback = () => {
  #|    const active = document.activeElement;
  #|    const selection = document.getSelection();
  #|    const ranges = Array.from({ length: selection?.rangeCount ?? 0 }, (_, i) =>
  #|      selection.getRangeAt(i).cloneRange());
  #|    const fieldSelection = typeof active?.selectionStart === 'number'
  #|      ? [active.selectionStart, active.selectionEnd, active.selectionDirection]
  #|      : null;
  #|    const field = document.createElement('textarea');
  #|    field.value = text;
  #|    field.readOnly = true;
  #|    field.tabIndex = -1;
  #|    field.style.cssText = 'position:fixed;inset-block-start:0;inset-inline-start:0;width:1px;height:1px;opacity:0;pointer-events:none';
  #|    const host = active?.closest('dialog:modal') ?? document.body;
  #|    host.append(field);
  #|    try {
  #|      field.focus({ preventScroll: true });
  #|      field.select();
  #|      return document.execCommand('copy');
  #|    } catch {
  #|      return false;
  #|    } finally {
  #|      field.remove();
  #|      if (active?.isConnected) {
  #|        active.focus({ preventScroll: true });
  #|        if (fieldSelection) active.setSelectionRange(...fieldSelection);
  #|      }
  #|      if (selection && !fieldSelection) {
  #|        selection.removeAllRanges();
  #|        for (const range of ranges) {
  #|          if (range.startContainer.isConnected && range.endContainer.isConnected) selection.addRange(range);
  #|        }
  #|      }
  #|    }
  #|  };
  #|  try {
  #|    if (navigator.clipboard?.writeText) {
  #|      navigator.clipboard.writeText(text).then(() => done(true), () => done(fallback()));
  #|      return;
  #|    }
  #|  } catch {}
  #|  done(fallback());
  #|}
