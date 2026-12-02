///|
/// Shared pointer and keyboard adapter for space, document, and folder lists. The caller
/// owns ordered data and persistence; this adapter never rewrites that data.
extern "js" fn listen_sortable_list(
  scope : String,
  reorder : (String, String, String, Bool) -> Unit,
  move_item : (String, String, String) -> Unit,
  reveal_folder : (String) -> Unit,
  can_place : (String, String) -> Bool,
) -> () -> Unit =
  #|(scope, reorder, moveItem, revealFolder, canPlace) => {
  #|  const controller = new AbortController();
  #|  const { signal } = controller;
  #|  const on = (type, listener, options = {}) => document.addEventListener(type, listener, { ...options, signal });
  #|  const selector = `[data-sort-scope="${scope}"]`;
  #|  const grip = '[data-sort-handle]', link = '[data-sort-link]';
  #|  const sortsFolders = scope === 'folders';
  #|  const filesItems = scope === 'documents' || sortsFolders;
  #|  const parentAttr = sortsFolders ? 'data-folder-parent' : 'data-document-folder';
  #|  const parentOf = list => list.getAttribute(parentAttr) ?? '';
  #|  const rows = list => [...list.children].filter(element => element.hasAttribute('data-sort-id'));
  #|  const id = row => row?.dataset.sortId || '';
  #|  const visibleRow = row => sortsFolders && row.firstElementChild?.matches('.sidebar-folder-row')
  #|    ? row.firstElementChild : row;
  #|  const closest = (element, selector) => element instanceof Element ? element.closest(selector) : null;
  #|  const listAt = element => closest(element, '[data-sort-scope]');
  #|  function control(element, controls) {
  #|    const handle = closest(element, controls);
  #|    return listAt(handle)?.matches(selector) ? handle : null;
  #|  }
  #|  const ready = list => list?.isConnected && list.matches(selector) && list.getAttribute('aria-busy') !== 'true';
  #|  const sameOrder = (source, target) => source === target ||
  #|    (filesItems && parentOf(source) === parentOf(target));
  #|  const disabled = handle => handle.disabled || handle.getAttribute('aria-disabled') === 'true';
  #|  function scroller(element, allowEmpty = false) {
  #|    for (let parent = element; parent && parent !== document.body; parent = parent.parentElement) {
  #|      if ((allowEmpty || parent.scrollHeight > parent.clientHeight) && /auto|scroll/.test(getComputedStyle(parent).overflowY)) return parent;
  #|    }
  #|    return document.scrollingElement;
  #|  }
  #|  const viewport = element => element === document.scrollingElement
  #|    ? { top: 0, bottom: innerHeight, height: innerHeight }
  #|    : element.getBoundingClientRect();
  #|  let drag = null, frame = 0, pending = null, suppress = false;
  #|  const rememberMove = (row, focus) => ({
  #|    list: row.parentElement, id: id(row), focus,
  #|    rects: new Map(rows(row.parentElement).map(item => [id(item), item.getBoundingClientRect()])),
  #|  });
  #|  function step(source, direction, focus) {
  #|    const row = source.closest('[data-sort-id]'), list = row?.parentElement;
  #|    if (!ready(list)) return;
  #|    const items = rows(list), next = items.indexOf(row) + direction;
  #|    if (next < 0 || next >= items.length) return;
  #|    pending = rememberMove(row, focus);
  #|    reorder(id(row), parentOf(list), direction < 0 ? id(items[next]) : id(items[next + 1]), false);
  #|  }
  #|  on('ourdocs:sorted', event => {
  #|    if (!pending || event.detail.scope !== scope || event.detail.id !== pending.id) return;
  #|    const state = pending;
  #|    pending = null;
  #|    const list = rows(state.list), row = list.find(item => id(item) === state.id);
  #|    if (row && (!sortsFolders || state.list.contains(document.activeElement) || document.activeElement === document.body)) {
  #|      visibleRow(row).scrollIntoView({ block: 'nearest', inline: 'nearest' });
  #|      row.querySelector(state.focus)?.focus({ preventScroll: true });
  #|    }
  #|    // Quick access animates pinned and open rows together.
  #|    if (scope === 'pinned-documents' || matchMedia('(prefers-reduced-motion: reduce)').matches) return;
  #|    for (const item of list) {
  #|      const old = state.rects.get(id(item)), now = item.getBoundingClientRect();
  #|      if (old && Math.abs(old.top - now.top) > 0.5) {
  #|        item.animate({ translate: [`0 ${old.top - now.top}px`, '0 0'] }, { duration: 150, easing: 'cubic-bezier(.2,.7,.2,1)' });
  #|      }
  #|    }
  #|  });
  #|  function clearMarker(list) {
  #|    if (!list) return;
  #|    list.removeAttribute('data-drop');
  #|    list.style.removeProperty('--sort-drop-y');
  #|  }
  #|  function setFolderTarget(state, folder) {
  #|    if (state.folder === folder) return;
  #|    state.folder?.removeAttribute('data-folder-drop-active');
  #|    state.folder = folder;
  #|    state.expandAt = folder?.dataset.folderClosed === 'true' ? performance.now() + 650 : Infinity;
  #|    folder?.setAttribute('data-folder-drop-active', '');
  #|  }
  #|  function showPreview(state) {
  #|    if (!state.preview) {
  #|      const preview = document.createElement('div');
  #|      preview.className = 'document-drag-preview';
  #|      preview.setAttribute('aria-hidden', 'true');
  #|      preview.textContent = state.row.dataset.sortTitle;
  #|      document.body.append(preview);
  #|      state.preview = preview;
  #|      state.previewSize = { width: preview.offsetWidth, height: preview.offsetHeight };
  #|    }
  #|    state.preview.hidden = false;
  #|    const { width, height } = state.previewSize;
  #|    const x = Math.max(8, Math.min(state.x + 12, innerWidth - width - 8));
  #|    const y = Math.max(8, Math.min(state.y + 12, innerHeight - height - 8));
  #|    state.preview.style.translate = `${x}px ${y}px`;
  #|  }
  #|  function destination(state) {
  #|    const { list, row, x, y } = state;
  #|    let append = false;
  #|    if (filesItems) {
  #|      // Capture keeps events on the source. The painted surface under the pointer owns the drop.
  #|      const hit = document.elementFromPoint(x, y);
  #|      const region = closest(hit, '[data-document-drag-region]');
  #|      if (region !== state.region) {
  #|        state.region = region;
  #|        state.hoverPort = region ? scroller(region, true) : null;
  #|      }
  #|      const folder = closest(hit, '[data-folder-drop-target]');
  #|      let intoFolder = !!folder;
  #|      if (sortsFolders && folder?.matches('[data-sidebar-folder], [data-folder-row]')) {
  #|        // The middle of a folder row files the item. Its edges place a sibling.
  #|        const { top, height } = folder.getBoundingClientRect();
  #|        intoFolder = y >= top + height / 4 && y <= top + 3 * height / 4;
  #|      }
  #|      const parent = folder?.dataset.folderDropTarget;
  #|      setFolderTarget(state, intoFolder && parent !== parentOf(list) && canPlace(id(row), parent) ? folder : null);
  #|      const belowSidebarItems = hit === region && region?.matches('.sidebar-tree') &&
  #|        y >= region.lastElementChild.getBoundingClientRect().bottom;
  #|      const hoveredList = listAt(hit);
  #|      const overSidebarDocuments = sortsFolders && hoveredList?.matches('.sidebar-documents');
  #|      append = belowSidebarItems || overSidebarDocuments;
  #|      let hitList = belowSidebarItems
  #|        ? region.querySelector(`${selector}[${parentAttr}=""]`)
  #|        : hoveredList;
  #|      if (overSidebarDocuments) {
  #|        // Each directory renders its folders immediately above its documents.
  #|        hitList = hoveredList.previousElementSibling;
  #|      }
  #|      const dropList = !intoFolder && ready(hitList) && canPlace(id(row), parentOf(hitList)) ? hitList : null;
  #|      if (state.dropList !== dropList) {
  #|        clearMarker(state.dropList);
  #|        state.dropList = dropList;
  #|      }
  #|      row.toggleAttribute('data-dragging-away', sortsFolders || dropList !== list);
  #|      if (sortsFolders || dropList !== list) {
  #|        row.style.removeProperty('translate');
  #|        showPreview(state);
  #|      } else if (state.preview) {
  #|        state.preview.hidden = true;
  #|      }
  #|    }
  #|    if (scope === 'pinned-documents') {
  #|      const bounds = list.getBoundingClientRect();
  #|      if (x < bounds.left || x > bounds.right || y < bounds.top || y > bounds.bottom) {
  #|        state.dropList = null;
  #|        row.style.removeProperty('translate');
  #|        clearMarker(list);
  #|        return;
  #|      }
  #|      state.dropList = list;
  #|    }
  #|    const dropList = state.dropList;
  #|    if (!dropList) return;
  #|    if (dropList === list && !sortsFolders) {
  #|      row.style.translate = `0 ${y - state.startY + state.scrollport.scrollTop - state.startScroll}px`;
  #|    }
  #|    const port = viewport(state.hoverPort ?? state.scrollport), clampedY = Math.max(port.top, Math.min(port.bottom, y));
  #|    const others = rows(dropList).filter(item => id(item) !== id(row));
  #|    const next = append ? null : others.find(item => {
  #|      const rect = visibleRow(item).getBoundingClientRect();
  #|      return rect.top + rect.height / 2 > clampedY;
  #|    });
  #|    state.before = id(next);
  #|    if (sameOrder(list, dropList) && state.before === id(row.nextElementSibling)) {
  #|      clearMarker(dropList);
  #|      return;
  #|    }
  #|    const origin = dropList.getBoundingClientRect().top;
  #|    const line = next ? next.getBoundingClientRect().top : others.at(-1)?.getBoundingClientRect().bottom ?? origin;
  #|    dropList.style.setProperty('--sort-drop-y', `${line - origin + dropList.scrollTop}px`);
  #|    dropList.setAttribute('data-drop', '');
  #|  }
  #|  function tick(time) {
  #|    if (!drag?.active) return;
  #|    if (!drag.handle.isConnected || !ready(drag.list)) {
  #|      finish(true, true);
  #|      return;
  #|    }
  #|    const elapsed = Math.min(32, time - (drag.time ?? time));
  #|    drag.time = time;
  #|    const port = drag.hoverPort;
  #|    if (port) {
  #|      const { top, bottom, height } = viewport(port);
  #|      const zone = Math.min(40, height / 3);
  #|      const penetration = Math.max(0, drag.y - bottom + zone) - Math.max(0, top + zone - drag.y);
  #|      const before = port.scrollTop;
  #|      if (zone > 0 && penetration !== 0) port.scrollTop += Math.max(-1, Math.min(1, penetration / zone)) * elapsed * 0.5;
  #|      if (port.scrollTop !== before) destination(drag);
  #|    }
  #|    if (time >= drag.expandAt && drag.folder?.isConnected) {
  #|      drag.expandAt = Infinity;
  #|      revealFolder(drag.folder.dataset.folderDropTarget);
  #|    }
  #|    frame = requestAnimationFrame(tick);
  #|  }
  #|  function finish(cancel = false, suppressClick = false) {
  #|    if (!drag) return;
  #|    const state = drag;
  #|    drag = null;
  #|    cancelAnimationFrame(frame);
  #|    const valid = state.active && !cancel && state.row.parentElement === state.list && ready(state.list);
  #|    const folder = valid && state.folder?.isConnected ? state.folder : null;
  #|    const dropList = valid && ready(state.dropList) ? state.dropList : null;
  #|    const reordering = dropList && sameOrder(state.list, dropList);
  #|    state.row.style.removeProperty('translate');
  #|    state.row.removeAttribute('data-dragging');
  #|    state.row.removeAttribute('data-dragging-away');
  #|    state.handle.removeEventListener('touchmove', preventTouchGesture);
  #|    clearMarker(state.dropList);
  #|    setFolderTarget(state, null);
  #|    state.preview?.remove();
  #|    if (state.active) document.documentElement.removeAttribute('data-list-dragging');
  #|    if (state.handle.hasPointerCapture(state.pointer)) state.handle.releasePointerCapture(state.pointer);
  #|    if (state.active && suppressClick) suppress = true;
  #|    if (folder) {
  #|      const target = folder.matches('a[href]') ? folder : folder.querySelector('a[href]');
  #|      target?.focus({ preventScroll: true });
  #|      moveItem(id(state.row), folder.dataset.folderDropTarget, '');
  #|    } else if (reordering && id(state.row.nextElementSibling) !== state.before) {
  #|      pending = rememberMove(state.row, state.fromLink ? link : grip);
  #|      reorder(id(state.row), parentOf(state.list), state.before, true);
  #|    } else if (dropList && !reordering) {
  #|      const anchor = rows(dropList).find(item => id(item) === state.before) ?? rows(dropList).at(-1);
  #|      const target = anchor?.querySelector('a[href]') ??
  #|        dropList.closest('.sidebar-folder-branch')?.querySelector('.sidebar-folder-link') ??
  #|        dropList.closest('nav')?.querySelector('.sidebar-tree-heading[data-folder-drop-target=""]');
  #|      target?.focus({ preventScroll: true });
  #|      moveItem(id(state.row), parentOf(dropList), state.before);
  #|    } else if (state.active || !state.fromLink) {
  #|      state.handle.focus({ preventScroll: true });
  #|    }
  #|  }
  #|  on('click', event => {
  #|    if (suppress && event.detail > 0) {
  #|      suppress = false;
  #|      event.preventDefault();
  #|      event.stopImmediatePropagation();
  #|      return;
  #|    }
  #|    const button = control(event.target, '[data-sort-step]');
  #|    if (button && !button.disabled) step(button, button.dataset.sortStep === 'up' ? -1 : 1, '.document-more');
  #|  }, { capture: true });
  #|  // Keep Chromium from treating a captured grip drag as a native touch gesture.
  #|  const preventTouchGesture = event => {
  #|    if (drag?.active && event.cancelable) event.preventDefault();
  #|  };
  #|  on('pointerdown', event => {
  #|    if (drag || !event.isPrimary || document.documentElement.hasAttribute('data-list-dragging')) return;
  #|    suppress = false;
  #|    const handle = control(event.target, `:is(${grip},${link})`);
  #|    if (!handle || disabled(handle) || event.button !== 0) return;
  #|    const fromLink = handle.matches(link);
  #|    if (fromLink && (event.pointerType === 'touch' || event.metaKey || event.ctrlKey || event.altKey || event.shiftKey)) return;
  #|    const row = handle.closest('[data-sort-id]'), list = row?.parentElement;
  #|    if (!ready(list)) return;
  #|    // Preserve normal title clicks and touch scrolling on links.
  #|    if (!fromLink) {
  #|      event.preventDefault();
  #|      handle.focus({ preventScroll: true });
  #|      handle.setPointerCapture(event.pointerId);
  #|      if (event.pointerType === 'touch') {
  #|        handle.addEventListener('touchmove', preventTouchGesture, { passive: false });
  #|      }
  #|    }
  #|    const port = scroller(list);
  #|    drag = {
  #|      handle, row, list, fromLink, scrollport: port, hoverPort: filesItems ? null : port,
  #|      pointer: event.pointerId, x: event.clientX, y: event.clientY,
  #|      startX: event.clientX, startY: event.clientY, startScroll: port.scrollTop,
  #|      active: false, dropList: list, folder: null, expandAt: Infinity,
  #|      region: null,
  #|      before: id(row.nextElementSibling), preview: null,
  #|    };
  #|  });
  #|  on('pointermove', event => {
  #|    if (!drag || event.pointerId !== drag.pointer) return;
  #|    drag.x = event.clientX;
  #|    drag.y = event.clientY;
  #|    const dy = drag.y - drag.startY;
  #|    const distance = filesItems ? Math.hypot(drag.x - drag.startX, dy) : Math.abs(dy);
  #|    if (!drag.active && distance > 4) {
  #|      if (!drag.handle.isConnected || !ready(drag.list)) {
  #|        finish(true);
  #|        return;
  #|      }
  #|      if (drag.fromLink) {
  #|        drag.handle.setPointerCapture(drag.pointer);
  #|        drag.handle.focus({ preventScroll: true });
  #|      }
  #|      drag.active = true;
  #|      drag.row.setAttribute('data-dragging', '');
  #|      document.documentElement.setAttribute('data-list-dragging', scope);
  #|      frame = requestAnimationFrame(tick);
  #|    }
  #|    if (drag.active) {
  #|      event.preventDefault();
  #|      destination(drag);
  #|    }
  #|  }, { passive: false });
  #|  on('pointerup', event => {
  #|    if (drag && event.pointerId === drag.pointer) {
  #|      if (drag.active) event.preventDefault();
  #|      drag.x = event.clientX;
  #|      drag.y = event.clientY;
  #|      if (drag.active) destination(drag);
  #|      finish(false, true);
  #|    }
  #|    if (suppress) setTimeout(() => { suppress = false; }, 0);
  #|  });
  #|  const cancelPointer = event => { if (drag && event.pointerId === drag.pointer) finish(true); };
  #|  on('pointercancel', cancelPointer);
  #|  on('lostpointercapture', cancelPointer);
  #|  window.addEventListener('blur', () => finish(true), { signal });
  #|  on('keydown', event => {
  #|    if (drag && event.key === 'Escape') {
  #|      event.preventDefault();
  #|      event.stopImmediatePropagation();
  #|      finish(true, true);
  #|      return;
  #|    }
  #|    const handle = control(event.target, `:is(${grip},${link})`);
  #|    if (drag || !handle || !['ArrowUp', 'ArrowDown'].includes(event.key)) return;
  #|    const fromLink = handle.matches(link);
  #|    if (fromLink && (!event.altKey || !event.shiftKey || event.ctrlKey || event.metaKey)) return;
  #|    event.preventDefault();
  #|    event.stopImmediatePropagation();
  #|    if (!disabled(handle)) step(handle, event.key === 'ArrowUp' ? -1 : 1, fromLink ? link : grip);
  #|  }, { capture: true });
  #|  return () => { finish(true); controller.abort(); };
  #| }

///|
fn sortable_title(attrs : Attrs) -> Attrs {
  attrs
  .attribute("data-sort-link", "")
  .draggable("false")
  .aria_keyshortcuts("Alt+Shift+ArrowUp Alt+Shift+ArrowDown")
}

///|
extern "js" fn settle_sortable(scope : String, id : String) -> Unit =
  #|(scope,id)=>document.dispatchEvent(new CustomEvent('ourdocs:sorted',{detail:{scope,id}}))
