///|
fn init {
  contain_menu_scroll()
}

///|
extern "js" fn contain_menu_scroll() -> Unit =
  #|() => {
  #|  if (typeof document === 'undefined') return;
  #|  const panels = [
  #|    '[data-editor-ui] :is([data-menu-component], .ui-select-options[data-select-open], [data-emoji-picker], .editor-datetime-popover, [data-color-dialog])',
  #|    '.mention-picker[data-positioned]'
  #|  ].join(', ');
  #|  const open = () => [...document.querySelectorAll(panels)].some(panel => panel.offsetWidth > 0);
  #|  const menuScrolls = (target, horizontal = false) => {
  #|    const panel = target.closest?.(panels);
  #|    for (let element = target; panel?.contains(element); element = element.parentElement) {
  #|      const overflow = horizontal ? 'overflowX' : 'overflowY';
  #|      const overflowing = horizontal
  #|        ? element.scrollWidth > element.clientWidth : element.scrollHeight > element.clientHeight;
  #|      if (overflowing && /^(auto|scroll)$/.test(getComputedStyle(element)[overflow])) return true;
  #|    }
  #|    return false;
  #|  };
  #|  const capture = { capture: true, passive: false };
  #|  let touchStart = null;
  #|  const wheel = event => {
  #|    if (event.ctrlKey || !open()) return;
  #|    const horizontal = event.shiftKey || Math.abs(event.deltaX) > Math.abs(event.deltaY);
  #|    if (!menuScrolls(event.target, horizontal)) event.preventDefault();
  #|  };
  #|  const touchMove = event => {
  #|    if (event.touches.length !== 1 || (!touchStart && !open())) return;
  #|    const touch = event.touches[0];
  #|    const horizontal = touchStart &&
  #|      Math.abs(touch.clientX - touchStart.x) > Math.abs(touch.clientY - touchStart.y);
  #|    if (!menuScrolls(event.target, horizontal)) event.preventDefault();
  #|  };
  #|  let listening = false;
  #|  const sync = () => {
  #|    const active = !!open() || touchStart !== null;
  #|    if (active === listening) return;
  #|    listening = active;
  #|    if (active) {
  #|      window.addEventListener('wheel', wheel, capture);
  #|      window.addEventListener('touchmove', touchMove, capture);
  #|    } else {
  #|      window.removeEventListener('wheel', wheel, capture);
  #|      window.removeEventListener('touchmove', touchMove, capture);
  #|    }
  #|  };
  #|  // Capture before outside dismissal so the same touch cannot close the menu
  #|  // and then turn into a background scroll gesture.
  #|  window.addEventListener('pointerdown', event => {
  #|    if (event.pointerType === 'touch' && event.isPrimary) {
  #|      touchStart = open() ? { x: event.clientX, y: event.clientY } : null;
  #|      sync();
  #|    }
  #|  }, true);
  #|  for (const name of ['touchend', 'touchcancel']) {
  #|    window.addEventListener(name, event => {
  #|      if (event.touches.length === 0 && touchStart) {
  #|        touchStart = null;
  #|        sync();
  #|      }
  #|    }, true);
  #|  }
  #|  window.addEventListener('keydown', event => {
  #|    const target = event.target;
  #|    if (event.defaultPrevented || event.isComposing || event.keyCode === 229 || !open()) return;
  #|    if (!['PageUp', 'PageDown', 'Home', 'End', 'ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight', ' '].includes(event.key)) return;
  #|    if (target.closest?.('input, textarea, select, [contenteditable]:not([contenteditable="false"])')) return;
  #|    if (event.key === ' ' && target.closest?.('button, [role="button"], [data-blocks-editor][aria-readonly="false"]')) return;
  #|    if (!menuScrolls(target, ['ArrowLeft', 'ArrowRight'].includes(event.key))) event.preventDefault();
  #|  });
  #|  new MutationObserver(sync).observe(document.documentElement, {
  #|    childList: true, subtree: true, attributes: true,
  #|    attributeFilter: ['data-select-open', 'data-positioned', 'data-positioning', 'data-selection-offscreen'],
  #|  });
  #|}
