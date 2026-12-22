///|
fn init {
  bind_select_events(@modal.sync_popup_sheet)
}

///|
extern "js" fn bind_select_events(
  sync_popup_sheet : (@modal.PopupSheetElement, String, Bool) -> Unit,
) -> Unit =
  #|syncPopupSheet => {
  #|  if (typeof document === 'undefined') return;
  #|  const nativePopover = 'showPopover' in HTMLElement.prototype;
  #|  const nativeAnchor = nativePopover && CSS.supports('position-area: block-end span-inline-end')
  #|    && CSS.supports('position-try-fallbacks: flip-block');
  #|  const compact = matchMedia('(max-width: 600px)');
  #|  let open = null;
  #|  let query = '', lastKey = 0;
  #|  const options = () => [...open.list.children];
  #|
  #|  function highlight(option) {
  #|    open.active?.removeAttribute('data-active');
  #|    open.active = option;
  #|    const focusTarget = open.search || open.trigger;
  #|    if (!option) { focusTarget.removeAttribute('aria-activedescendant'); return; }
  #|    option.setAttribute('data-active', '');
  #|    focusTarget.setAttribute('aria-activedescendant', option.id);
  #|    const row = option.getBoundingClientRect();
  #|    const list = open.list.getBoundingClientRect();
  #|    if (row.top < list.top) open.list.scrollTop += row.top - list.top;
  #|    else if (row.bottom > list.bottom) open.list.scrollTop += row.bottom - list.bottom;
  #|  }
  #|
  #|  function close() {
  #|    if (!open) return;
  #|    const { trigger, panel, active, search } = open;
  #|    open = null;
  #|    observer.disconnect();
  #|    query = '';
  #|    active?.removeAttribute('data-active');
  #|    trigger.setAttribute('aria-expanded', 'false');
  #|    search?.setAttribute('aria-expanded', 'false');
  #|    (search || trigger).removeAttribute('aria-activedescendant');
  #|    panel.removeAttribute('data-select-open');
  #|    syncPopupSheet(panel, 'select', false);
  #|    if (nativePopover && panel.matches(':popover-open')) panel.hidePopover();
  #|    if (search && document.activeElement === search) search.blur();
  #|  }
  #|
  #|  function position() {
  #|    if (!open) return;
  #|    const { trigger, panel, surface } = open;
  #|    if (!trigger.isConnected || trigger.disabled || !panel.isConnected) return close();
  #|    const sheet = compact.matches && trigger.hasAttribute('data-code-language-select');
  #|    syncPopupSheet(panel, 'select', sheet);
  #|    if (sheet) {
  #|      panel.removeAttribute('data-select-anchor');
  #|      panel.style.removeProperty('left');
  #|      panel.style.removeProperty('top');
  #|      panel.style.removeProperty('max-height');
  #|      return;
  #|    }
  #|    if (nativeAnchor && !surface && !panel.hasAttribute('data-select-anchor')) {
  #|      const anchor = `--select-${CSS.escape(trigger.id)}`;
  #|      trigger.style.setProperty('anchor-name', anchor);
  #|      panel.style.setProperty('position-anchor', anchor);
  #|      panel.setAttribute('data-select-anchor', '');
  #|    }
  #|    const target = trigger.getBoundingClientRect();
  #|    const pane = surface?.closest('[data-editor-scrollport]')?.getBoundingClientRect();
  #|    const viewport = window.visualViewport;
  #|    const left = Math.max(pane?.left ?? 0, viewport?.offsetLeft ?? 0);
  #|    const top = Math.max(pane?.top ?? 0, viewport?.offsetTop ?? 0);
  #|    const right = Math.min(pane?.right ?? innerWidth, (viewport?.offsetLeft ?? 0) + (viewport?.width ?? innerWidth));
  #|    const bottom = Math.min(pane?.bottom ?? innerHeight, (viewport?.offsetTop ?? 0) + (viewport?.height ?? innerHeight));
  #|    if (pane && (target.bottom <= top || target.top >= bottom || target.right <= left || target.left >= right)) return close();
  #|    if (nativePopover && !panel.matches(':popover-open')) panel.showPopover({ source: trigger });
  #|    panel.style.setProperty('--ui-select-trigger-width', `${Math.min(target.width, right - left - 16)}px`);
  #|    if (nativeAnchor && !surface) return;
  #|    const below = bottom - target.bottom - 12;
  #|    const above = target.top - top - 12;
  #|    const wanted = Math.min(open.list.scrollHeight + (open.search?.offsetHeight || 0) + 8, 240);
  #|    const flip = below < wanted && above > below;
  #|    panel.style.maxHeight = `${Math.max(0, Math.min(240, flip ? above : below))}px`;
  #|    const box = panel.getBoundingClientRect();
  #|    const rtl = getComputedStyle(trigger).direction === 'rtl';
  #|    const start = rtl !== trigger.hasAttribute('data-select-align-end') ? target.right - box.width : target.left;
  #|    const origin = nativePopover ? null : surface?.getBoundingClientRect();
  #|    panel.style.left = `${Math.max(left + 8, Math.min(start, right - box.width - 8)) - (origin?.left ?? 0)}px`;
  #|    panel.style.top = `${(flip ? target.top - box.height - 4 : target.bottom + 4) - (origin?.top ?? 0)}px`;
  #|  }
  #|
  #|  const observer = new MutationObserver(records => {
  #|    position();
  #|    if (open?.search && records.some(record => open.list.contains(record.target))) {
  #|      const items = options();
  #|      highlight((!open.search.value && items.find(option => option.getAttribute('aria-selected') === 'true')) || items[0]);
  #|    }
  #|  });
  #|
  #|  function show(trigger, fromEnd = false) {
  #|    close();
  #|    const panel = document.getElementById(trigger.dataset.uiSelectPanelId);
  #|    const list = document.getElementById(trigger.getAttribute('aria-controls'));
  #|    if (!panel || !list || trigger.disabled) return;
  #|    const search = panel.querySelector('[data-ui-select-search]');
  #|    // Keep editor dropdowns within their scrollport even when they open in the top layer.
  #|    const surface = trigger.hasAttribute('data-select-align-end') ||
  #|      trigger.hasAttribute('data-code-language-select') && trigger.closest('[data-editor-scrollport]')
  #|      ? trigger.closest('.blocks-surface') : null;
  #|    panel.setAttribute('data-select-open', '');
  #|    trigger.setAttribute('aria-expanded', 'true');
  #|    search?.setAttribute('aria-expanded', 'true');
  #|    open = { trigger, panel, list, search, surface, active: null };
  #|    position();
  #|    if (!open) return;
  #|    const items = options();
  #|    highlight(items.find(option => option.getAttribute('aria-selected') === 'true')
  #|      || (fromEnd ? items.at(-1) : items[0]));
  #|    observer.observe(list, { childList: true, subtree: true, characterData: true });
  #|    observer.observe(trigger, { attributes: true, attributeFilter: ['disabled'] });
  #|    observer.observe(document.body, { childList: true, subtree: true });
  #|    search?.focus({ preventScroll: true });
  #|  }
  #|
  #|  document.addEventListener('click', event => {
  #|    const trigger = event.target.closest?.('[data-ui-select-trigger]');
  #|    if (trigger && !trigger.disabled) {
  #|      if (open?.trigger === trigger) close();
  #|      else { trigger.focus({ preventScroll: true }); show(trigger); }
  #|    } else if (open?.list.contains(event.target) && event.target.closest?.('[role="option"]')) {
  #|      if (open.trigger.disabled) event.stopImmediatePropagation();
  #|      open.trigger.focus({ preventScroll: true });
  #|      close();
  #|    }
  #|  }, true);
  #|
  #|  document.addEventListener('keydown', event => {
  #|    const searching = !!open?.search && event.target === open.search;
  #|    const trigger = searching ? open.trigger : event.target.closest?.('[data-ui-select-trigger]');
  #|    if (!trigger || trigger.disabled || event.isComposing || event.keyCode === 229
  #|      || event.ctrlKey || event.metaKey || event.altKey) return;
  #|    const key = event.key;
  #|    const expanded = open?.trigger === trigger;
  #|    if (expanded && key === 'Tab') {
  #|      if (searching) trigger.focus({ preventScroll: true });
  #|      else open.active?.click();
  #|      close();
  #|      return;
  #|    }
  #|    if (!expanded && key === 'Escape') return;
  #|    const navigation = ['ArrowDown', 'ArrowUp', 'Home', 'End'].includes(key);
  #|    const activate = key === 'Enter' || key === ' ';
  #|    const printable = !activate && key.length === 1;
  #|    if (searching && !['ArrowDown', 'ArrowUp', 'Enter', 'Escape'].includes(key)) return;
  #|    if (!navigation && !activate && !printable && key !== 'Escape') return;
  #|    event.preventDefault();
  #|    event.stopImmediatePropagation();
  #|    if (key === 'Escape') { trigger.focus({ preventScroll: true }); return close(); }
  #|    if (!expanded) show(trigger, key === 'ArrowUp' || key === 'End');
  #|    if (!open) return;
  #|    if (activate) { if (expanded) open.active?.click(); return; }
  #|    const items = options();
  #|    if (!items.length) return;
  #|    const current = items.indexOf(open.active);
  #|    if (key === 'Home') highlight(items[0]);
  #|    else if (key === 'End') highlight(items.at(-1));
  #|    else if (expanded && key === 'ArrowUp') highlight(items[Math.max(0, current - 1)]);
  #|    else if (expanded && key === 'ArrowDown') highlight(items[Math.min(items.length - 1, current + 1)]);
  #|    else if (printable) {
  #|      const letter = key.toLocaleLowerCase();
  #|      const now = performance.now();
  #|      const repeated = query === letter;
  #|      query = now - lastKey > 700 || repeated ? letter : query + letter;
  #|      lastKey = now;
  #|      const start = expanded && query.length === 1 ? current + 1 : Math.max(0, current);
  #|      const ordered = [...items.slice(start), ...items.slice(0, start)];
  #|      const match = ordered.find(option => option.textContent.trim().toLocaleLowerCase().startsWith(query));
  #|      if (match) highlight(match);
  #|    }
  #|  }, true);
  #|
  #|  document.addEventListener('mousedown', event => {
  #|    if (open?.list.contains(event.target) && event.target.closest?.('[role="option"]')) event.preventDefault();
  #|  }, true);
  #|  document.addEventListener('pointerdown', event => {
  #|    if (!open || open.trigger.contains(event.target)) return;
  #|    const { panel } = open;
  #|    if (!panel.contains(event.target)) return close();
  #|    if (event.target === panel && panel.hasAttribute('data-select-sheet')) {
  #|      const { left, top, right, bottom } = panel.getBoundingClientRect();
  #|      if (event.clientX < left || event.clientX > right || event.clientY < top || event.clientY > bottom) close();
  #|    }
  #|  }, true);
  #|  document.addEventListener('focusin', event => {
  #|    if (open && event.target !== open.trigger && !open.panel.contains(event.target)) close();
  #|  });
  #|  document.addEventListener('close', event => {
  #|    if (open && event.target.contains(open.trigger)) close();
  #|  }, true);
  #|  window.addEventListener('resize', position, { passive: true });
  #|  window.visualViewport?.addEventListener('resize', position, { passive: true });
  #|  window.visualViewport?.addEventListener('scroll', position, { passive: true });
  #|  window.addEventListener('scroll', event => {
  #|    const pane = open?.surface?.closest('[data-editor-scrollport]');
  #|    if (pane && (pane.scrollTop < -1 || pane.scrollTop > pane.scrollHeight - pane.clientHeight + 1)) return;
  #|    if (open && event.target !== open.list) position();
  #|  }, { capture: true, passive: true });
  #|}
