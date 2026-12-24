///|
// Browser-only bridge: input, hit testing, geometry, and selection painting.
extern "js" fn register(
  id : String,
  initial : String,
  callback : (String) -> Unit,
  clipboard : (String) -> String,
  copy_clipboard : (ClipboardEvent, String) -> Bool,
  clipboard_fragment : (ClipboardEvent) -> String,
  clipboard_files : (ClipboardEvent) -> FixedArray[ImageFile],
  paste_images : (String, FixedArray[ImageFile]) -> Bool,
  drop_files : ((String, Bool, String, FixedArray[ImageFile]) -> Unit)?,
  begin_text_move : (Int32, Int32) -> ((String, Int32, String) -> Unit)?,
  input_context : InputContext,
  syntax : SyntaxBridge,
  mermaid : (MermaidRoot) -> () -> Unit,
  make_drop_indicator : () -> DropIndicator,
) -> Bridge =
  #|(id, initial, callback, clipboard, copyClipboard, clipboardFragment, clipboardFiles, pasteImages, dropFiles, beginTextMove, inputContext, syntax, mermaid, makeDropIndicator) => {
  #|  const key = Symbol.for('ourdocs.blocks.input.v1');
  #|  if (!document[key]) {
  #|    const selectionName = 'ourdocs-blocks-selection';
  #|    const imeName = 'ourdocs-blocks-ime';
  #|    const dragSourceName = 'ourdocs-blocks-drag-source';
  #|    const macOS = /Mac/i.test(navigator.userAgentData?.platform || navigator.platform || '');
  #|    const isWebKit = navigator.vendor === 'Apple Computer, Inc.' && navigator.userAgent.includes('AppleWebKit/');
  #|    const manager = { entries: new Map(), active: null, attached: null, context: null, composing: false, owner: null, mathSources: new WeakMap() };
  #|    const available = () => typeof Highlight === 'function' && !!globalThis.CSS?.highlights;
  #|    const send = (entry, kind, values = {}) => {
  #|      if (entry && !entry.disposed && (!entry.inputLocks.size || kind === 'blur')) entry.callback(JSON.stringify({ kind, start: 0, end: 0, text: '', anchor: 0, focus: 0, ...values }));
  #|    };
  #|    const renderInlineMath = root => {
  #|      const renderer = globalThis.katex;
  #|      if (!renderer) return;
  #|      for (const formula of root.querySelectorAll('[data-inline-math], [data-display-math]')) {
  #|        const target = formula.querySelector('[data-math-render]') || formula.lastElementChild;
  #|        const source = formula.firstElementChild.textContent;
  #|        if (manager.mathSources.get(target) === source) continue;
  #|        manager.mathSources.set(target, source);
  #|        formula.removeAttribute('data-math-rendered');
  #|        if (source.length > 4096) { target.replaceChildren(); continue; }
  #|        try {
  #|          renderer.render(source, target, {
  #|            displayMode: formula.hasAttribute('data-display-math'),
  #|            output: 'htmlAndMathml',
  #|            throwOnError: true,
  #|            trust: false,
  #|            maxExpand: 1000,
  #|            maxSize: 20,
  #|          });
  #|          formula.setAttribute('data-math-rendered', '');
  #|        } catch {
  #|          target.replaceChildren();
  #|        }
  #|      }
  #|    };
  #|    const leaves = entry => [...entry.element.querySelectorAll('[data-block-id]')];
  #|    const scrollAtEdge = (entry, y, inset, step, viewport = null) => {
  #|      const pane = entry?.element?.closest('[data-editor-scrollport]');
  #|      let { top, bottom } = pane?.getBoundingClientRect() ?? { top: 0, bottom: innerHeight };
  #|      if (viewport) {
  #|        top = Math.max(top, viewport.offsetTop);
  #|        bottom = Math.min(bottom, viewport.offsetTop + viewport.height);
  #|      }
  #|      const delta = y < top + inset ? -step : y > bottom - inset ? step : 0;
  #|      if (!delta) return false;
  #|      const scroller = pane || document.scrollingElement;
  #|      const before = scroller.scrollTop;
  #|      scroller.scrollTop += delta;
  #|      return scroller.scrollTop !== before;
  #|    };
  #|    const codeChrome = '.blocks-code-controls, [data-code-resize], .blocks-mermaid-layout, [data-mermaid-preview]';
  #|    const codeScroll = source => source?.parentElement?.dataset.codeScroll === 'true' ? source.parentElement : null;
  #|    const codeViewport = body => {
  #|      const bounds = body.getBoundingClientRect();
  #|      const top = bounds.top + body.clientTop, left = bounds.left + body.clientLeft;
  #|      const gutter = body.querySelector(':scope > .blocks-code-gutter');
  #|      return { top, bottom: top + body.clientHeight, left: left + (gutter?.offsetWidth || 0), right: left + body.clientWidth };
  #|    };
  #|    const chromeOwnsFocus = entry => !!document.querySelector(`[data-editor-chrome="${entry.id}"]`)?.contains(document.activeElement);
  #|    const isReadOnly = entry => entry.state.readOnly || entry.element?.getAttribute('aria-readonly') === 'true';
  #|    const clearBlockSelection = entry => entry.element?.querySelectorAll('[data-block-selected]').forEach(el=>el.removeAttribute('data-block-selected'));
  #|    const leafElement = (entry, id) => id && entry.element.querySelector(`[data-block-id="${CSS.escape(id)}"]`);
  #|    const previewFrame = leaf => leaf?.closest('[data-mermaid-layout="preview"]');
  #|    const concealedLeaf = leaf => foldedContent(leaf) || previewFrame(leaf);
  #|    const emptyInlineCodeOffset = (entry, element) => {
  #|      const id = element.closest('[data-block-id]')?.dataset.blockId;
  #|      const leaf = entry.state.leaves.find(leaf => leaf.id === id);
  #|      return leaf ? leaf.start + Number(element.dataset.emptyInlineCode) : null;
  #|    };
  #|    const emptyInlineCodeElement = (entry, offset) => {
  #|      if (!entry.state.emptyInlineCodes.includes(offset)) return null;
  #|      const leaf = entry.state.leaves.find(leaf => offset <= leaf.start + leaf.text.length);
  #|      return leafElement(entry, leaf?.id)?.querySelector(`[data-empty-inline-code="${offset - leaf.start}"]`);
  #|    };
  #|    const foldedContent = element => element?.closest('[data-folded-content]');
  #|    const visibleLeaf = (entry, index, direction) => {
  #|      const list = entry.state.leaves, leaf = list[index];
  #|      if (!leaf || !foldedContent(leafElement(entry, leaf.id))) return leaf;
  #|      const visible = new Set(leaves(entry).filter(element => !foldedContent(element)).map(element => element.dataset.blockId));
  #|      for (let i = index; i >= 0 && i < list.length; i += direction) {
  #|        if (visible.has(list[i].id)) return list[i];
  #|      }
  #|    };
  #|    const inlineCodeBoundary = (entry, offset) => {
  #|      const leaf = entry.state.leaves.find(leaf => offset <= leaf.start + leaf.text.length);
  #|      const local = offset - leaf?.start;
  #|      const span = leaf?.inline_code_spans.find(([start, end]) => start === local || end === local);
  #|      return span ? { leaf, atStart: span[0] === local } : null;
  #|    };
  #|    const inlineMathBoundary = (entry, offset) => {
  #|      for (const leaf of entry.state.leaves) {
  #|        const span = leaf.math_spans.find(([start, end]) => start <= offset && offset <= end);
  #|        if (!span) continue;
  #|        const start = span[0] - leaf.start, end = span[1] - leaf.start;
  #|        const formula = leafElement(entry, leaf.id)?.querySelector(`[data-inline-math][data-math-start="${start}"][data-math-end="${end}"]`);
  #|        if (formula) return { formula, atStart: offset - span[0] < (span[1] - span[0]) / 2 };
  #|      }
  #|      return null;
  #|    };
  #|    const textLocation = (element, remaining, after) => {
  #|      const walker = document.createTreeWalker(element, NodeFilter.SHOW_TEXT | NodeFilter.SHOW_ELEMENT, {
  #|        acceptNode: node => node.matches?.('[data-inline-math]') ? NodeFilter.FILTER_ACCEPT :
  #|          node.parentElement?.closest('[data-inline-math]') ? NodeFilter.FILTER_REJECT :
  #|          node.nodeType === Node.TEXT_NODE ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_SKIP,
  #|      });
  #|      let node;
  #|      let last;
  #|      while ((node = walker.nextNode())) {
  #|        if (node.nodeType === Node.ELEMENT_NODE) {
  #|          const length = Number(node.dataset.mathEnd) - Number(node.dataset.mathStart);
  #|          const parent = node.parentNode, index = [...parent.childNodes].indexOf(node);
  #|          last = { node: parent, offset: index + 1 };
  #|          if (remaining <= length) {
  #|            return remaining > 0 && remaining * 2 >= length ? last : { node: parent, offset: index };
  #|          }
  #|          remaining -= length;
  #|        } else {
  #|          last = { node, offset: node.length };
  #|          if (remaining < node.length || (remaining === node.length && !after)) return { node, offset: remaining };
  #|          remaining -= node.length;
  #|        }
  #|      }
  #|      return last || { node: element, offset: 0 };
  #|    };
  #|    const location = (entry, offset, after = false) => {
  #|      offset = Math.max(0, Math.min(offset, entry.state.text.length));
  #|      let leaf = entry.state.leaves.at(-1);
  #|      for (const next of entry.state.leaves) { if (offset <= next.start + next.text.length) { leaf = next; break; } }
  #|      const element = leafElement(entry, leaf.id);
  #|      if (!element) return null;
  #|      if (leaf.is_atom) {
  #|        const parent=element.parentNode,index=[...parent.childNodes].indexOf(element);
  #|        return {node:parent,offset:index+(offset>leaf.start?1:0)};
  #|      }
  #|      return textLocation(element, Math.max(0, Math.min(offset - leaf.start, leaf.text.length)), after);
  #|    };
  #|    const rangeBetween = (a, b) => {
  #|      if (!a || !b) return null;
  #|      const result = document.createRange();
  #|      result.setStart(a.node, a.offset);
  #|      result.setEnd(b.node, b.offset);
  #|      return result;
  #|    };
  #|    const range = (entry, start, end = start, after = false) => {
  #|      const a = location(entry, start, after);
  #|      return rangeBetween(a, start === end ? a : location(entry, end));
  #|    };
  #|    const clearHighlight = name => {
  #|      // Mutate the registered Highlight before removing it: WebKit needs
  #|      // range-removal invalidation as well as the registry update.
  #|      const highlights = globalThis.CSS?.highlights;
  #|      highlights?.get(name)?.clear();
  #|      highlights?.delete(name);
  #|    };
  #|    const clearHighlights = () => {
  #|      clearHighlight(selectionName);
  #|      clearHighlight(imeName);
  #|    };
  #|    const replaceHighlight = (name, ranges) => {
  #|      if (!ranges.length) { clearHighlight(name); return; }
  #|      const current = CSS.highlights.get(name);
  #|      if (!current) { CSS.highlights.set(name, new Highlight(...ranges)); return; }
  #|      const previous = [...current];
  #|      const sameRange = (a, b) => a.startContainer === b.startContainer && a.startOffset === b.startOffset && a.endContainer === b.endContainer && a.endOffset === b.endOffset;
  #|      if (previous.length === ranges.length && previous.every((range, i) => sameRange(range, ranges[i]))) return;
  #|      // Keep the registered Highlight nonempty throughout drag updates.
  #|      // Add the new render-bound ranges before retiring the previous ones;
  #|      // clear() is reserved for actually removing a selection or preedit.
  #|      for (const range of ranges) current.add(range);
  #|      for (const range of previous) current.delete(range);
  #|    };
  #|    const staticRange = current => {
  #|      // Registered ranges describe this render only. Live Range endpoints
  #|      // can expand to surrounding text while the renderer replaces nodes.
  #|      return current && new StaticRange({
  #|        startContainer: current.startContainer, startOffset: current.startOffset,
  #|        endContainer: current.endContainer, endOffset: current.endOffset,
  #|      });
  #|    };
  #|    const highlightRange = (entry, start, end) => staticRange(range(entry, start, end));
  #|    const wholeCodeBlock = (leaf, start, end) => {
  #|      if (!leaf?.language) return false;
  #|      const last = leaf.start + leaf.text.length;
  #|      return start <= leaf.start && last <= end && (start < leaf.start || last < end);
  #|    };
  #|    const highlightRanges = (entry, start, end, wholeCodes = null) => {
  #|      const ranges=[];
  #|      // A DOM range spanning a code block would also color its header
  #|      // and gutter. Split mixed selections at the text-bearing leaves.
  #|      if (wholeCodes?.size || entry.element.querySelector('[data-table-id]')) {
  #|        for (const leaf of entry.state.leaves) {
  #|          if (leaf.start >= end) break;
  #|          if (leaf.is_atom || wholeCodes?.has(leaf.id)) continue;
  #|          const left = Math.max(start - leaf.start, 0);
  #|          const right = Math.min(end - leaf.start, leaf.text.length);
  #|          const element = right > left && leafElement(entry, leaf.id);
  #|          if (element) {
  #|            ranges.push(staticRange(rangeBetween(textLocation(element, left, false), textLocation(element, right, false))));
  #|          }
  #|        }
  #|        return ranges;
  #|      }
  #|      // Replaced image elements must not enter text highlights: Chromium can
  #|      // paint their entire rectangle with the opaque selection background.
  #|      let cursor=start;
  #|      for(const leaf of entry.state.leaves){
  #|        if(!leaf.is_atom||leaf.start+1<=cursor||leaf.start>=end)continue;
  #|        if(cursor<leaf.start){const range=highlightRange(entry,cursor,leaf.start);if(range)ranges.push(range);}
  #|        cursor=leaf.start+1;
  #|      }
  #|      if(cursor<end){const range=highlightRange(entry,cursor,end);if(range)ranges.push(range);}
  #|      return ranges;
  #|    };
  #|    const inlineCodeCaretRect = (entry, offset, { leaf, atStart }, inside) => {
  #|      const blockEdge = offset === leaf.start + (atStart ? 0 : leaf.text.length);
  #|      const softBreak = atStart && entry.state.text[offset - 1] === '\u2028';
  #|      const outsideWithoutGlyph = !inside && (blockEdge || softBreak);
  #|      const after = atStart === (inside || outsideWithoutGlyph);
  #|      const current = range(entry, offset, offset, after);
  #|      const rects = current?.getClientRects();
  #|      const glyph = after ? rects?.[rects.length - 1] : rects?.[0];
  #|      if (!glyph?.height) return null;
  #|      let x = glyph.x;
  #|      if (outsideWithoutGlyph) {
  #|        // At a line break or block edge, measure the outside caret from the code glyph.
  #|        const code = current.startContainer.parentElement?.closest('code');
  #|        if (code) {
  #|          const style = getComputedStyle(code);
  #|          const inset = atStart
  #|            ? parseFloat(style.marginInlineStart) + parseFloat(style.paddingInlineStart)
  #|            : parseFloat(style.marginInlineEnd) + parseFloat(style.paddingInlineEnd);
  #|          x += (atStart === (style.direction === 'rtl') ? 1 : -1) * inset;
  #|        }
  #|      }
  #|      return new DOMRect(x, glyph.y, 1, glyph.height);
  #|    };
  #|    const localInlineCodeSide = (entry, offset) => {
  #|      const { anchor, focus, caretInCode } = entry.state;
  #|      return offset === anchor && offset === focus ? caretInCode : null;
  #|    };
  #|    const emptyInlineCodeCaretRect = (element, side) => {
  #|      const rect = element.getBoundingClientRect();
  #|      const style = getComputedStyle(element), rtl = style.direction === 'rtl';
  #|      let x = rect.x + rect.width / 2;
  #|      if (side === 'before') x = rtl ? rect.right + parseFloat(style.marginInlineStart) : rect.left - parseFloat(style.marginInlineStart);
  #|      if (side === 'after') x = rtl ? rect.left - parseFloat(style.marginInlineEnd) : rect.right + parseFloat(style.marginInlineEnd);
  #|      return new DOMRect(x, rect.y + 1, 1, rect.height - 2);
  #|    };
  #|    const caretRect = (entry, offset, affinity = entry.caretAffinity, insideCode = localInlineCodeSide(entry, offset)) => {
  #|      const math = inlineMathBoundary(entry, offset);
  #|      if (math) {
  #|        const rect = math.formula.getBoundingClientRect();
  #|        const rtl = getComputedStyle(math.formula).direction === 'rtl';
  #|        if (rect.height) return new DOMRect(math.atStart === rtl ? rect.right : rect.left, rect.top, 1, rect.height);
  #|      }
  #|      const side = insideCode === null ? '' : entry.state.emptyInlineCodeSide;
  #|      const empty = side && emptyInlineCodeElement(entry, offset);
  #|      if (empty) return emptyInlineCodeCaretRect(empty, side);
  #|      const boundary = insideCode === null ? null : inlineCodeBoundary(entry, offset);
  #|      if (boundary) {
  #|        const rect = inlineCodeCaretRect(entry, offset, boundary, insideCode);
  #|        if (rect) return rect;
  #|      }
  #|      const position = location(entry, offset);
  #|      const element = position?.node.nodeType === Node.TEXT_NODE ? position.node.parentElement : position?.node;
  #|      const block = element?.closest('[data-block-id]') || entry.element;
  #|      const preview = previewFrame(block);
  #|      if (preview) {
  #|        const box = preview.getBoundingClientRect();
  #|        const leaf = entry.state.leaves.find(leaf => leaf.id === block.dataset.blockId);
  #|        return new DOMRect(offset === leaf.start ? box.left : box.right, box.top, 1, box.height);
  #|      }
  #|      const atom=entry.state.leaves.find(leaf=>leaf.is_atom&&offset>=leaf.start&&offset<=leaf.start+1);
  #|      if(atom){const el=leafElement(entry,atom.id),rect=(el||entry.element).getBoundingClientRect();return new DOMRect(offset>atom.start?rect.right:rect.left,rect.top,1,rect.height);}
  #|      const blockCaret = () => {
  #|        const bounds = block.getBoundingClientRect();
  #|        const styles = getComputedStyle(block);
  #|        const height = parseFloat(styles.lineHeight) || parseFloat(styles.fontSize) * 1.6;
  #|        return new DOMRect(bounds.left, bounds.top, 1, height);
  #|      };
  #|      // An empty leaf's BR may expose no collapsed Range rectangle. Its
  #|      // newline spans the previous leaf, whose last glyph is not this caret.
  #|      if (!block.textContent) {
  #|        const placeholder = block.querySelector('br')?.getBoundingClientRect();
  #|        return placeholder?.height ? new DOMRect(placeholder.left, placeholder.top, 1, placeholder.height) : blockCaret();
  #|      }
  #|      // A collapsed range after LF can still report the preceding line.
  #|      // Use the following glyph, or the trailing empty-row placeholder.
  #|      if (offset > 0 && (entry.state.text[offset - 1] === '\u2028' || block.dataset.codeLanguage && entry.state.text.charCodeAt(offset - 1) === 10)) {
  #|        const leaf = entry.state.leaves.find(leaf => leaf.id === block.dataset.blockId);
  #|        const following = offset < (leaf?.start ?? 0) + (leaf?.text.length ?? 0)
  #|          ? range(entry, offset, offset + 1)?.getClientRects()[0]
  #|          : block.querySelector('br')?.getBoundingClientRect();
  #|        if (following?.height) return new DOMRect(following.left, following.top, 1, following.height);
  #|      }
  #|      const rects = range(entry, offset)?.getClientRects();
  #|      const collapsed = affinity?.offset === offset && affinity.after ? rects?.[rects.length - 1] : rects?.[0];
  #|      if (collapsed?.height) return new DOMRect(collapsed.x, collapsed.y, 1, collapsed.height);
  #|      const previous = offset > 0 ? range(entry, offset - 1, offset)?.getClientRects() : null;
  #|      const next = range(entry, offset, Math.min(offset + 1, entry.state.text.length))?.getClientRects();
  #|      const rect = next?.[0] || previous?.[previous.length - 1];
  #|      if (rect?.height) return new DOMRect(next?.[0] ? rect.left : rect.right, rect.top, 1, rect.height);
  #|      return blockCaret();
  #|    };
  #|    const matchesLeaf = (element, leaf) => {
  #|      if (element.dataset.blockId !== leaf.id) return false;
  #|      if (leaf.is_atom) return element.hasAttribute('data-block-atomic');
  #|      const rendered = leaf.math_spans.length && element.querySelector('[data-math-render]') ? element.cloneNode(true) : element;
  #|      if (rendered !== element) rendered.querySelectorAll('[data-math-render]').forEach(target => target.remove());
  #|      return rendered.textContent === (leaf.language ? leaf.text : leaf.text.replace(/\u2028/g, '\n'));
  #|    };
  #|    const matchesRender = (entry, rendered = leaves(entry)) => {
  #|      const empty = [...entry.element.querySelectorAll('[data-empty-inline-code]')];
  #|      return empty.length === entry.state.emptyInlineCodes.length &&
  #|        empty.every(element => entry.state.emptyInlineCodes.includes(emptyInlineCodeOffset(entry, element))) &&
  #|        rendered.length === entry.state.leaves.length && rendered.every((element, index) => matchesLeaf(element, entry.state.leaves[index]));
  #|    };
  #|    const codeCaretVisible = (source, rect) => {
  #|      const body = codeScroll(source);
  #|      if (!body) return true;
  #|      const viewport = codeViewport(body);
  #|      return rect.top >= viewport.top && rect.bottom <= viewport.bottom &&
  #|        rect.left >= viewport.left && rect.left < viewport.right;
  #|    };
  #|    const revealCaret = entry => {
  #|      const { anchor, focus } = entry.state;
  #|      const offset = manager.composing ? Math.max(anchor, focus) : focus;
  #|      const leaf = entry.state.leaves.find(leaf => offset <= leaf.start + leaf.text.length);
  #|      const source = leafElement(entry, leaf?.id);
  #|      if (!source || foldedContent(source)) return;
  #|      const preview = previewFrame(source);
  #|      if (preview && !isSelectedPreview(entry, leaf)) return;
  #|      const block = preview || source;
  #|      const inset = 8;
  #|      const nearest = (start, end, min, max) => {
  #|        if (start < min) return start - min - inset;
  #|        if (end > max) return Math.min(start - min, end - max + inset);
  #|        return 0;
  #|      };
  #|      const scrollable = /^(auto|scroll)$/;
  #|      const root = document.scrollingElement;
  #|      const viewport = window.visualViewport;
  #|      const viewLeft = viewport?.offsetLeft ?? 0, viewTop = viewport?.offsetTop ?? 0;
  #|      const viewRight = viewLeft + (viewport?.width ?? document.documentElement.clientWidth);
  #|      const visualBottom = viewTop + (viewport?.height ?? document.documentElement.clientHeight);
  #|      const keyboardBounds=navigator.virtualKeyboard?.boundingRect;
  #|      const keyboardBottom=keyboardBounds?.height?keyboardBounds.top:document.documentElement.clientHeight;
  #|      const chrome=document.querySelector(`[data-editor-chrome="${entry.id}"]`);
  #|      const mobileToolbar=chrome?.querySelector('[data-mobile-keyboard-toolbar]:popover-open');
  #|      const mobileInset=parseFloat(chrome?.style.getPropertyValue('--editor-viewport-inset'))||0;
  #|      const toolbarBottom=innerHeight-mobileInset-(mobileToolbar?.getBoundingClientRect().height||0);
  #|      const viewBottom = Math.min(visualBottom, keyboardBottom, toolbarBottom);
  #|      // Inner scrollports move the caret before the outer ones measure it.
  #|      // Unbounded code blocks scroll horizontally on the source itself.
  #|      let caret = caretRect(entry, offset);
  #|      for (let port = block; port && port !== root; port = port.parentElement) {
  #|        const style = getComputedStyle(port);
  #|        const x = scrollable.test(style.overflowX) && port.scrollWidth > port.clientWidth;
  #|        const y = scrollable.test(style.overflowY) && port.scrollHeight > port.clientHeight;
  #|        if (!x && !y) continue;
  #|        const frame = port.getBoundingClientRect();
  #|        const left = frame.left + port.clientLeft, top = frame.top + port.clientTop;
  #|        const bounds = port === codeScroll(block) ? codeViewport(port) :
  #|          { left, top, right: left + port.clientWidth, bottom: top + port.clientHeight };
  #|        // The app scrolls its reading pane while the root is fixed. A software
  #|        // keyboard can cover part of this pane without resizing its layout.
  #|        if (port.hasAttribute('data-editor-scrollport') && bounds.top < viewBottom && bounds.bottom > viewTop) {
  #|          bounds.top = Math.max(bounds.top, viewTop);
  #|          bounds.bottom = Math.min(bounds.bottom, viewBottom);
  #|        }
  #|        const dx = x ? nearest(caret.left, caret.right, bounds.left, bounds.right) : 0;
  #|        const dy = y ? nearest(caret.top, caret.bottom, bounds.top, bounds.bottom) : 0;
  #|        if (dx || dy) {
  #|          port.scrollBy({ left: dx, top: dy, behavior: 'instant' });
  #|          caret = caretRect(entry, offset);
  #|        }
  #|      }
  #|      const dx = nearest(caret.left, caret.right, viewLeft, viewRight);
  #|      const dy = nearest(caret.top, caret.bottom, viewTop, viewBottom);
  #|      if (dx || dy) window.scrollBy({ left: dx, top: dy, behavior: 'instant' });
  #|    };
  #|    const fitCodeChrome = source => {
  #|      const body = codeScroll(source);
  #|      if (!body?.offsetHeight) return;
  #|      const frame = body.parentElement;
  #|      const minimum = frame.offsetHeight - body.offsetHeight + parseFloat(getComputedStyle(body).minBlockSize);
  #|      const size = minimum + 'px';
  #|      if (frame.style.getPropertyValue('--blocks-code-min-height') !== size) {
  #|        frame.style.setProperty('--blocks-code-min-height', size);
  #|      }
  #|    };
  #|    const paintCodeNumbers = (leaf, source) => {
  #|      const gutter=source.parentElement.querySelector(':scope > .blocks-code-gutter');
  #|      if(!gutter||previewFrame(source)||source.textContent!==leaf.text)return;
  #|      const style=getComputedStyle(source);
  #|      const lineHeight=parseFloat(style.lineHeight),padding=parseFloat(style.paddingBlockStart);
  #|      const wrapped=source.dataset.wordWrap==='true';
  #|      const lines=gutter.codeSource===leaf.text?gutter.codeLines:leaf.text.split('\n');
  #|      let from = 0, to = lines.length;
  #|      if (wrapped && !source.getClientRects().length) return;
  #|      if (!wrapped && lines.length > 128) {
  #|        const rect = source.getBoundingClientRect();
  #|        const viewport = codeScroll(source)?.getBoundingClientRect();
  #|        const top = Math.max(0, viewport?.top ?? 0), bottom = Math.min(innerHeight, viewport?.bottom ?? innerHeight);
  #|        from = Math.min(lines.length, Math.max(0, Math.floor((top - rect.top - padding) / lineHeight) - 16));
  #|        to = Math.max(from, Math.min(lines.length, Math.ceil((bottom - rect.top) / lineHeight) + 16));
  #|      }
  #|      const layout=[wrapped ? source.clientWidth : 0,lineHeight,padding,wrapped,from,to].join(':');
  #|      if(gutter.codeLayout===layout&&gutter.codeSource===leaf.text)return;
  #|      gutter.codeLayout=layout;gutter.codeSource=leaf.text;gutter.codeLines=lines;
  #|      gutter.style.setProperty('--code-number-digits',String(lines.length).length);
  #|      const range=document.createRange(),node=source.firstChild;
  #|      const first=wrapped&&node?.nodeType===Node.TEXT_NODE&&node.length>0?(range.setStart(node,0),range.setEnd(node,1),range.getBoundingClientRect().top):null;
  #|      const fragment=document.createDocumentFragment();
  #|      let offset=0,previous=padding-lineHeight;
  #|      for(let index=from;index<to;index++){
  #|        let top=padding+index*lineHeight;
  #|        if(first !== null){
  #|          let row;
  #|          if(offset<node.length){
  #|            range.setStart(node,offset);range.setEnd(node,offset+1);
  #|            row=range.getClientRects()[0];
  #|          }else row=source.querySelector('br')?.getBoundingClientRect();
  #|          top=Math.max(previous+lineHeight,row?.height?padding+row.top-first:0);
  #|          previous=top;offset+=lines[index].length+1;
  #|        }
  #|        const number=document.createElement('span');
  #|        number.textContent=String(index+1);number.style.insetBlockStart=top+'px';
  #|        fragment.append(number);
  #|      }
  #|      gutter.replaceChildren(fragment);
  #|    };
  #|    const bounds = entry => {
  #|      if (manager.active !== entry || !manager.context || entry.state.readOnly) return;
  #|      if (!matchesRender(entry)) return;
  #|      const { anchor, focus } = entry.state;
  #|      const focused = entry.state.leaves.find(leaf => focus <= leaf.start + leaf.text.length);
  #|      if (concealedLeaf(leafElement(entry, focused?.id))) return;
  #|      const emptySide = entry.state.emptyInlineCodeSide;
  #|      const empty = emptySide && emptyInlineCodeElement(entry, focus);
  #|      const edge = anchor === focus ? inlineCodeBoundary(entry, focus) : null;
  #|      const after = empty ? emptySide === 'after' : edge && edge.atStart === entry.state.caretInCode;
  #|      // Keep a collapsed DOM selection inside the native editing host.
  #|      // Chromium derives the platform input type from this root even when
  #|      // EditContext owns text; clearing it can disable non-ASCII IMEs.
  #|      if(entry.element.editContext&&document.activeElement===entry.element){
  #|        const native = document.getSelection();
  #|        let point = location(entry, focus, after);
  #|        if (empty) {
  #|          const parent = empty.parentNode, index = [...parent.childNodes].indexOf(empty);
  #|          point = emptySide === 'before' || emptySide === 'after'
  #|            ? { node: parent, offset: index + (after ? 1 : 0) }
  #|            : { node: empty, offset: 0 };
  #|        }
  #|        if(native&&point&&(!native.isCollapsed||native.anchorNode!==point.node||native.anchorOffset!==point.offset))native.collapse(point.node,point.offset);
  #|      }
  #|      // A replacement starts at the ordered selection boundary. Once an IME
  #|      // owns a preedit, its active endpoint supplies the candidate caret.
  #|      const offset=manager.composing?Math.max(anchor,focus):Math.min(anchor,focus);
  #|      const rect=caretRect(entry,offset,null),position=location(entry,offset,after);
  #|      const element = empty && (emptySide === 'inside' || emptySide === 'selected')
  #|        ? empty : (position.node.nodeType === Node.TEXT_NODE ? position.node.parentElement : position.node);
  #|      manager.context.updateControlBounds(entry.element.getBoundingClientRect());
  #|      if (manager.context.updateCaretBounds) {
  #|        // The textarea normalizes selection direction, so its native caret
  #|        // row is selectionEnd even when the logical range was reversed.
  #|        manager.context.updateCaretBounds(rect,getComputedStyle(element),Math.max(anchor,focus));
  #|      } else manager.context.updateSelectionBounds(rect);
  #|    };
  #|    const peerColors = ['#a33e37', '#286b57', '#8054a3', '#92611f', '#216d88', '#ae426a'];
  #|    const peerFills = ['#f5d8d4', '#d5ece2', '#e9ddf5', '#f2e4c6', '#d3eaf3', '#f3dce6'];
  #|    const clearPeers = entry => {
  #|      for (let i = 0; i < 6; i++) clearHighlight(`ourdocs-peer-${entry.id}-${i}`);
  #|      entry.peerLayer?.replaceChildren();
  #|    };
  #|    const paintPeers = entry => {
  #|      const peers = entry.state.peers;
  #|      if (!entry.peerLayer || !peers?.length || entry.suspendPeers ||
  #|          entry.state.composing || !matchesRender(entry)) {
  #|        clearPeers(entry);
  #|        return;
  #|      }
  #|      const ranges = Array.from({length: 6}, () => []);
  #|      const host = entry.element.parentElement;
  #|      const parent = host.getBoundingClientRect();
  #|      const pane = entry.element.closest('[data-editor-scrollport]') || host;
  #|      const paneRect = pane === host ? parent : pane.getBoundingClientRect();
  #|      const paneLeft = paneRect.left + pane.clientLeft;
  #|      const paneTop = paneRect.top + pane.clientTop;
  #|      const viewport = {
  #|        left: Math.max(0, paneLeft),
  #|        right: Math.min(document.documentElement.clientWidth, paneLeft + pane.clientWidth),
  #|        top: Math.max(0, paneTop),
  #|        bottom: Math.min(document.documentElement.clientHeight, paneTop + pane.clientHeight),
  #|      };
  #|      const markers = [];
  #|      for (const peer of peers) {
  #|        const color = peer.color;
  #|        if (!Number.isInteger(color) || color < 0 || color >= 6) continue;
  #|        if (peer.anchor !== peer.focus) {
  #|          ranges[color].push(...highlightRanges(entry, Math.min(peer.anchor, peer.focus), Math.max(peer.anchor, peer.focus)));
  #|        }
  #|        const focused = entry.state.leaves.find(leaf => peer.focus <= leaf.start + leaf.text.length);
  #|        const block = leafElement(entry, focused?.id);
  #|        if (foldedContent(block)) continue;
  #|        const rect = caretRect(entry, peer.focus, null, null);
  #|        if (!codeCaretVisible(block, rect)) continue;
  #|        const clip = block ? annotationBounds(block, entry.element, viewport) : viewport;
  #|        if (rect.left < clip.left || rect.left + 2 > clip.right ||
  #|            rect.top < clip.top || rect.bottom > clip.bottom) continue;
  #|        const caret = document.createElement('span');
  #|        caret.className = 'blocks-peer-caret';
  #|        caret.dataset.peerId = String(peer.id);
  #|        caret.dataset.peerAnchor = String(peer.anchor);
  #|        caret.dataset.peerFocus = String(peer.focus);
  #|        caret.style.color = peerColors[color];
  #|        caret.style.left = `${rect.left - parent.left}px`;
  #|        caret.style.top = `${rect.top - parent.top}px`;
  #|        caret.style.height = `${rect.height}px`;
  #|        const label = document.createElement('span');
  #|        label.className = 'blocks-peer-label';
  #|        label.style.backgroundColor = peerColors[color];
  #|        label.style.maxInlineSize = `${viewport.right - viewport.left}px`;
  #|        label.textContent = peer.name;
  #|        caret.append(label);
  #|        markers.push({ caret, label, rect });
  #|      }
  #|      for (let i = 0; i < 6; i++) {
  #|        const name = `ourdocs-peer-${entry.id}-${i}`;
  #|        replaceHighlight(name, ranges[i]);
  #|        const highlight = CSS.highlights.get(name);
  #|        if (highlight) highlight.priority = -1;
  #|      }
  #|      entry.peerLayer.replaceChildren(...markers.map(({ caret }) => caret));
  #|      const positions = markers.map(({ label, rect }) => {
  #|        const { width, height } = label.getBoundingClientRect();
  #|        const preferredLeft = rect.left + width <= viewport.right ? rect.left : rect.left + 2 - width;
  #|        const left = Math.max(viewport.left, Math.min(preferredLeft, viewport.right - width));
  #|        const preferredTop = rect.top - height >= viewport.top ? rect.top - height : rect.bottom;
  #|        const top = Math.max(viewport.top, Math.min(preferredTop, viewport.bottom - height));
  #|        return { label, left: left - rect.left, top: top - rect.top };
  #|      });
  #|      for (const { label, left, top } of positions) {
  #|        label.style.left = `${left}px`;
  #|        label.style.top = `${top}px`;
  #|      }
  #|    };
  #|    const revealAnnotation = (leaf, current, covered) => {
  #|      const pane = leaf.closest('[data-editor-scrollport]');
  #|      const behavior = matchMedia('(prefers-reduced-motion: reduce)').matches ? 'instant' : 'smooth';
  #|      const nestedScrolls = [];
  #|      const firstRect = () => [...current.getClientRects()].find(box => box.width && box.height);
  #|      const nearest = (start, end, min, max) => {
  #|        if (start < min) return start - min;
  #|        if (end - start <= max - min) return Math.max(0, end - max);
  #|        return start >= max ? start - min : 0;
  #|      };
  #|      // Measure again at each ancestor because the inner scroll moves the range.
  #|      for (let port = leaf; port && port !== pane && port !== document.scrollingElement; port = port.parentElement) {
  #|        const overflowsX = port.scrollWidth > port.clientWidth;
  #|        const overflowsY = port.scrollHeight > port.clientHeight;
  #|        if (!overflowsX && !overflowsY) continue;
  #|        const style = getComputedStyle(port);
  #|        const scrollable = /^(auto|scroll|hidden)$/;
  #|        const x = overflowsX && scrollable.test(style.overflowX);
  #|        const y = overflowsY && scrollable.test(style.overflowY);
  #|        if (!x && !y) continue;
  #|        const box = firstRect();
  #|        if (!box) break;
  #|        const bounds = port.dataset.codeScroll === 'true' ? codeViewport(port) : null;
  #|        const frame = port.getBoundingClientRect();
  #|        const left = frame.left + port.clientLeft, top = frame.top + port.clientTop;
  #|        const previousLeft = port.scrollLeft, previousTop = port.scrollTop;
  #|        port.scrollBy({
  #|          left: x ? nearest(box.left, box.right, bounds?.left ?? left, bounds?.right ?? left + port.clientWidth) : 0,
  #|          top: y ? nearest(box.top, box.bottom, bounds?.top ?? top, bounds?.bottom ?? top + port.clientHeight) : 0,
  #|          behavior: 'instant',
  #|        });
  #|        if (behavior === 'smooth' && (port.scrollLeft !== previousLeft || port.scrollTop !== previousTop)) {
  #|          nestedScrolls.push({ port, previousLeft, previousTop, left: port.scrollLeft, top: port.scrollTop });
  #|        }
  #|      }
  #|      const box = firstRect();
  #|      // Resolve the final coordinates first. Restore and animate each inner port before the frame paints.
  #|      for (const { port, previousLeft, previousTop, left, top } of nestedScrolls) {
  #|        port.scrollTo({ left: previousLeft, top: previousTop, behavior: 'instant' });
  #|        port.scrollTo({ left, top, behavior });
  #|      }
  #|      if (!box) {
  #|        leaf.scrollIntoView({ block: 'center', inline: 'nearest', behavior });
  #|        return;
  #|      }
  #|      const frame = pane?.getBoundingClientRect();
  #|      const left = (frame?.left ?? 0) + (pane?.clientLeft ?? 0);
  #|      const top = (frame?.top ?? 0) + (pane?.clientTop ?? 0);
  #|      const height = pane?.clientHeight ?? innerHeight;
  #|      (pane || window).scrollBy({
  #|        left: nearest(box.left, box.right, left, left + (pane?.clientWidth ?? innerWidth)),
  #|        top: box.top - top - Math.max(0, height - covered) * 0.33,
  #|        behavior,
  #|      });
  #|    };
  #|    // Chromium can suppress the comment decoration over an existing underline.
  #|    const needsAnnotationFallback = (block, range) => isWebKit ||
  #|      [...block.querySelectorAll('a, .blocks-underline')].some(element => range.intersectsNode(element));
  #|    const annotationStyle = entry => {
  #|      if (entry.annotationStyle) return;
  #|      entry.annotationStyle = document.createElement('style');
  #|      const active = '::highlight(ourdocs-annotation-' + entry.id + ')';
  #|      const activeLine = '::highlight(ourdocs-annotation-active-line-' + entry.id + ')';
  #|      const markers = '::highlight(ourdocs-annotation-markers-' + entry.id + ')';
  #|      const background = `${active} { background-color: var(--blocks-annotation-fill); }`;
  #|      entry.annotationStyle.textContent = isWebKit ? background :
  #|        `${background}
  #|         ${activeLine}, ${markers} {
  #|           text-decoration: underline 2px var(--blocks-annotation-underline, #fad355);
  #|           text-underline-offset: 2px;
  #|         }
  #|         @media (forced-colors: active) {
  #|           ${activeLine}, ${markers} { text-decoration-color: Highlight; }
  #|         }`;
  #|      document.head.append(entry.annotationStyle);
  #|    };
  #|    const annotationHitSlop = 2;
  #|    const annotationScrollers = '.blocks-code-block, [data-code-scroll="true"], .blocks-table-scroller';
  #|    const annotationBounds = (block, surface, viewport) => {
  #|      const bounds = { left: viewport.left, right: viewport.right, top: viewport.top, bottom: viewport.bottom };
  #|      for (let port = block.closest(annotationScrollers); port && surface.contains(port); port = port.parentElement.closest(annotationScrollers)) {
  #|        if (port === block && codeScroll(block)) continue;
  #|        const frame = port.getBoundingClientRect();
  #|        const left = frame.left + port.clientLeft, top = frame.top + port.clientTop;
  #|        const clip = port.dataset.codeScroll === 'true' ? codeViewport(port)
  #|          : { left, top, right: left + port.clientWidth, bottom: top + port.clientHeight };
  #|        bounds.left = Math.max(bounds.left, clip.left);
  #|        bounds.right = Math.min(bounds.right, clip.right);
  #|        bounds.top = Math.max(bounds.top, clip.top);
  #|        bounds.bottom = Math.min(bounds.bottom, clip.bottom);
  #|      }
  #|      return bounds;
  #|    };
  #|    const paintAnnotationFallback = (entry, active) => {
  #|      const targets = entry.annotationFallbackRanges;
  #|      if (!targets?.size && !active) {
  #|        entry.annotationLines?.toggleAttribute('data-visible', false);
  #|        return;
  #|      }
  #|      const surface = entry.element, host = surface.parentElement;
  #|      const origin = host.getBoundingClientRect();
  #|      const viewport = surface.closest('[data-editor-scrollport]')?.getBoundingClientRect()
  #|        ?? { left: 0, right: innerWidth, top: 0, bottom: innerHeight };
  #|      const lines = new Map();
  #|      const measure = (current, bounds) => {
  #|        for (const rect of current.getClientRects()) {
  #|          const x = Math.max(rect.left, bounds.left), right = Math.min(rect.right, bounds.right);
  #|          const y = rect.bottom;
  #|          if (x >= right || !rect.height || y < bounds.top || y + annotationHitSlop > bounds.bottom) continue;
  #|          const top = y - origin.top - host.clientTop;
  #|          if (!lines.has(top)) lines.set(top, []);
  #|          lines.get(top).push([x - origin.left - host.clientLeft, right - origin.left - host.clientLeft]);
  #|        }
  #|      };
  #|      for (const [block, markers] of targets ?? []) {
  #|        const box = block.getBoundingClientRect();
  #|        if (box.bottom < viewport.top || box.top > viewport.bottom) continue;
  #|        const bounds = annotationBounds(block, surface, viewport);
  #|        for (const range of markers) measure(range, bounds);
  #|      }
  #|      if (active) measure(active.range, annotationBounds(active.block, surface, viewport));
  #|      const segments = [];
  #|      for (const [top, intervals] of lines) {
  #|        intervals.sort((a, b) => a[0] - b[0]);
  #|        let segment = null;
  #|        for (const [left, right] of intervals) {
  #|          if (segment && left <= segment.right) {
  #|            segment.right = Math.max(segment.right, right);
  #|          } else {
  #|            segment = { left, right, top };
  #|            segments.push(segment);
  #|          }
  #|        }
  #|      }
  #|      entry.annotationLines?.toggleAttribute('data-visible', true);
  #|      const geometry = JSON.stringify(segments);
  #|      if (geometry === entry.annotationLineGeometry) return;
  #|      entry.annotationLineGeometry = geometry;
  #|      if (!entry.annotationLines) {
  #|        const layer = document.createElement('div');
  #|        layer.className = 'blocks-annotation-lines';
  #|        layer.setAttribute('aria-hidden', 'true');
  #|        layer.setAttribute('data-visible', '');
  #|        host.append(layer);
  #|        entry.annotationLines = layer;
  #|      }
  #|      const children = document.createDocumentFragment();
  #|      for (const { left, top, right } of segments) {
  #|        const line = document.createElement('span');
  #|        line.className = 'blocks-annotation-line';
  #|        Object.assign(line.style, { left: left + 'px', top: top + 'px', width: (right - left) + 'px', height: annotationHitSlop + 'px' });
  #|        children.append(line);
  #|      }
  #|      entry.annotationLines.replaceChildren(children);
  #|    };
  #|    const paintAnnotationMarkers = (entry, rendered) => {
  #|      if (!entry.annotationMarkersDirty) return;
  #|      entry.annotationMarkersDirty = false;
  #|      const targets = new Map();
  #|      entry.annotationTargets = targets;
  #|      const fallback = new Map();
  #|      entry.annotationFallbackRanges = fallback;
  #|      const name = 'ourdocs-annotation-markers-' + entry.id;
  #|      if (!entry.annotationMarkers?.length || entry.state.composing) { clearHighlight(name); return; }
  #|      const ranges = [];
  #|      const indices = new Map(rendered.map(element => [element.dataset.blockId, element]));
  #|      const source = new Map(entry.state.leaves.map(leaf => [leaf.id, leaf]));
  #|      for (const marker of entry.annotationMarkers) {
  #|        const leaf = source.get(marker.block), element = indices.get(marker.block);
  #|        if (!leaf || leaf.is_atom || !element || foldedContent(element) ||
  #|            !matchesLeaf(element, leaf) || marker.start < leaf.start ||
  #|            marker.end > leaf.start + leaf.text.length ||
  #|            entry.state.text.slice(marker.start, marker.end) !== marker.text) continue;
  #|        const current = rangeBetween(
  #|          textLocation(element, marker.start - leaf.start, true),
  #|          textLocation(element, marker.end - leaf.start, false),
  #|        );
  #|        if (!current) continue;
  #|        if (!targets.has(element)) targets.set(element, []);
  #|        targets.get(element).push({ ...marker, range: current });
  #|        if (needsAnnotationFallback(element, current)) {
  #|          if (!fallback.has(element)) fallback.set(element, []);
  #|          fallback.get(element).push(current);
  #|        } else {
  #|          ranges.push(staticRange(current));
  #|        }
  #|      }
  #|      if (ranges.length) annotationStyle(entry);
  #|      replaceHighlight(name, ranges);
  #|      const highlight = CSS.highlights.get(name);
  #|      if (highlight) highlight.priority = -3;
  #|    };
  #|    const annotationAt = (entry, target, x, y) => {
  #|      if (entry.annotationMarkersDirty || !entry.annotationTargets?.size ||
  #|          entry.inputLocks.size || entry.state.composing || manager.composing ||
  #|          target?.closest('a, button, input, textarea, [data-mention-id]') ||
  #|          entry.element.dataset.gridResizeAxis) return null;
  #|      const candidates = entry.annotationTargets.get(target?.closest('[data-block-id]'));
  #|      let closest = null;
  #|      for (const candidate of candidates ?? []) {
  #|        if (closest && closest.end - closest.start <= candidate.end - candidate.start) continue;
  #|        if ([...candidate.range.getClientRects()].some(rect =>
  #|          rect.width > 0 && x >= rect.left && x <= rect.right &&
  #|          y >= rect.top && y <= rect.bottom + annotationHitSlop
  #|        )) closest = candidate;
  #|      }
  #|      return closest?.id ?? null;
  #|    };
  #|    const paintAnnotation = entry => {
  #|      const name = 'ourdocs-annotation-' + entry.id;
  #|      const line = 'ourdocs-annotation-active-line-' + entry.id;
  #|      const clear = () => {
  #|        clearHighlight(name);
  #|        clearHighlight(line);
  #|      };
  #|      const annotation = entry.annotation;
  #|      const target = annotation && entry.state.leaves.find(leaf => leaf.id === annotation.block);
  #|      if (!annotation || entry.state.composing || !matchesRender(entry) ||
  #|          !target || annotation.start < target.start || annotation.end > target.start + target.text.length ||
  #|          entry.state.text.slice(annotation.start, annotation.end) !== annotation.text) {
  #|        if (entry.annotationStyle) clear();
  #|        return;
  #|      }
  #|      const leaf = leafElement(entry, annotation.block);
  #|      let folded = foldedContent(leaf);
  #|      if (!leaf || folded) {
  #|        clear();
  #|        if (folded && annotation.jump > 0 && entry.annotationJump !== annotation.jump) {
  #|          for (let parent = foldedContent(folded.parentElement); parent; parent = foldedContent(parent.parentElement)) folded = parent;
  #|          send(entry, 'reveal-heading', { text: folded.dataset.foldedContent });
  #|        }
  #|        return;
  #|      }
  #|      const current = range(entry, annotation.start, annotation.end, true);
  #|      if (!current) { clear(); return; }
  #|      annotationStyle(entry);
  #|      const highlight = [staticRange(current)];
  #|      const fallback = needsAnnotationFallback(leaf, current);
  #|      replaceHighlight(name, highlight);
  #|      CSS.highlights.get(name).priority = -2;
  #|      replaceHighlight(line, fallback ? [] : highlight);
  #|      const underline = CSS.highlights.get(line);
  #|      if (underline) underline.priority = -1;
  #|      if (annotation.jump > 0 && entry.annotationJump !== annotation.jump) {
  #|        revealAnnotation(leaf, current, annotation.covered);
  #|        entry.annotationJump = annotation.jump;
  #|      }
  #|      if (fallback) return { block: leaf, range: current };
  #|    };
  #|    const paint = entry => {
  #|      if (!entry.element || entry.disposed) return;
  #|      const rendered=leaves(entry);
  #|      if(rendered.length===entry.state.leaves.length)for(const [index,leaf] of entry.state.leaves.entries()){
  #|        const node = rendered[index];
  #|        if (leaf.language && node.dataset.blockId === leaf.id) {
  #|          fitCodeChrome(node);
  #|          paintCodeNumbers(leaf, node);
  #|        }
  #|      }
  #|      const active = manager.active === entry && !entry.inputLocks.size;
  #|      const ready = active && matchesRender(entry, rendered);
  #|      if (entry.pendingCaretReveal && ready) {
  #|        entry.pendingCaretReveal = false;
  #|        if (document.activeElement === entry.element || chromeOwnsFocus(entry)) revealCaret(entry);
  #|      }
  #|      paintPeers(entry);
  #|      const markersChanged = entry.annotationMarkersDirty;
  #|      paintAnnotationMarkers(entry, rendered);
  #|      if (markersChanged) {
  #|        entry.element.dispatchEvent(new Event('ourdocs-annotation-markers', { bubbles: true }));
  #|      }
  #|      const annotation = (entry.annotation || entry.annotationStyle) && paintAnnotation(entry);
  #|      paintAnnotationFallback(entry, annotation);
  #|      const caret = entry.element.parentElement.querySelector('[data-blocks-caret]');
  #|      if (!active) {
  #|        entry.pendingCaretReveal = false;
  #|        entry.paintTouchHandles?.(false);
  #|        entry.syntax.focusBracket('', 0);
  #|        clearBlockSelection(entry);
  #|        if (caret) caret.hidden = true;
  #|        return;
  #|      }
  #|      const { anchor, focus } = entry.state;
  #|      if (!ready) {
  #|        entry.paintTouchHandles?.(false);
  #|        entry.syntax.focusBracket('', 0);
  #|        clearHighlights();
  #|        clearBlockSelection(entry);
  #|        // Model input is synchronous; Rabbita may render on a later frame.
  #|        // Mutation observation will repaint after the matching DOM arrives.
  #|        if (caret) caret.hidden = true;
  #|        return;
  #|      }
  #|      const start=Math.min(anchor,focus),end=Math.max(anchor,focus),showBlocks=(document.activeElement===entry.element||chromeOwnsFocus(entry))&&document.hasFocus();
  #|      const bracketLeaf = anchor === focus && !manager.composing && !entry.state.composing &&
  #|        !entry.state.readOnly && document.hasFocus() &&
  #|        (document.activeElement === entry.element || manager.context?.ownsFocus?.(entry.element))
  #|        ? entry.state.leaves.find(leaf => focus <= leaf.start + leaf.text.length)
  #|        : null;
  #|      entry.syntax.focusBracket(bracketLeaf?.id ?? '', bracketLeaf ? focus - bracketLeaf.start : 0);
  #|      const selectedBlocks=new Set(), wholeCodes=new Set();
  #|      if(showBlocks&&entry.state.selectedCode){
  #|        const selected=leafElement(entry,entry.state.selectedCode)?.closest('.blocks-code-container');
  #|        if(selected)selectedBlocks.add(selected);
  #|      }
  #|      if(start!==end){
  #|        const tableBounds=new Map();
  #|        for(const [index,leaf] of entry.state.leaves.entries()){
  #|          const el=rendered[index],last=leaf.start+leaf.text.length;
  #|          if (wholeCodeBlock(leaf, start, end) || previewFrame(el) && start <= leaf.start && end >= last) {
  #|            wholeCodes.add(leaf.id);
  #|            const code = el.closest('.blocks-code-container');
  #|            if (showBlocks && code) selectedBlocks.add(code);
  #|          }
  #|          if (!showBlocks) continue;
  #|          if(leaf.is_atom&&start<=leaf.start&&end>=last)selectedBlocks.add(el);
  #|          for(let table=el.closest('[data-table-id]');table;table=table.parentElement.closest('[data-table-id]')){
  #|            const bounds=tableBounds.get(table);
  #|            tableBounds.set(table,[bounds?.[0]??leaf.start,last]);
  #|          }
  #|        }
  #|        for(const [table,[first,last]] of tableBounds)if(start<=first&&end>=last)selectedBlocks.add(table);
  #|      }
  #|      for(const el of entry.element.querySelectorAll('[data-block-selected]'))if(!selectedBlocks.has(el))el.removeAttribute('data-block-selected');
  #|      for(const el of selectedBlocks)el.setAttribute('data-block-selected','');
  #|      if (anchor !== focus && !manager.composing) {
  #|        replaceHighlight(selectionName, highlightRanges(entry, start, end, wholeCodes));
  #|      } else {
  #|        clearHighlight(selectionName);
  #|      }
  #|      if (caret) {
  #|        const atom=entry.state.leaves.some(leaf=>leaf.is_atom&&focus>=leaf.start&&focus<=leaf.start+1);
  #|        const visible = !atom && !entry.state.selectedCode && entry.state.emptyInlineCodeSide !== 'selected' && anchor === focus && document.activeElement === entry.element && !isReadOnly(entry) &&
  #|          !concealedLeaf(leafElement(entry, entry.state.leaves.find(leaf => focus <= leaf.start + leaf.text.length)?.id));
  #|        caret.toggleAttribute('data-inactive', !document.hasFocus() || document.hidden);
  #|        caret.hidden = !visible;
  #|        if (visible) {
  #|          const rect = caretRect(entry, focus);
  #|          const block = leafElement(entry, entry.state.leaves.find(leaf => focus <= leaf.start + leaf.text.length)?.id);
  #|          const scroller = block?.closest('.blocks-table-scroller');
  #|          const table = scroller?.getBoundingClientRect();
  #|          caret.hidden = !codeCaretVisible(block, rect) || !!table && (rect.left < table.left || rect.right > table.right);
  #|          const parent = entry.element.parentElement.getBoundingClientRect();
  #|          caret.style.left = `${rect.left - parent.left}px`;
  #|          caret.style.top = `${rect.top - parent.top}px`;
  #|          caret.style.height = `${rect.height}px`;
  #|        }
  #|      }
  #|      const composingRanges = entry.formats.map(format => highlightRange(entry, format.rangeStart, format.rangeEnd)).filter(Boolean);
  #|      entry.paintTouchHandles?.(document.hasFocus() && !document.hidden && !manager.composing && !entry.state.composing);
  #|      replaceHighlight(imeName, composingRanges);
  #|      bounds(entry);
  #|    };
  #|    const schedule = entry => {
  #|      if (entry.frame) return;
  #|      entry.frame = requestAnimationFrame(() => { entry.frame = 0; paint(entry); });
  #|    };
  #|    // Only local edits and keyboard navigation request a reveal. Plain sync,
  #|    // pointer selection and scroll events can repaint without moving the page.
  #|    const requestCaretReveal = entry => {
  #|      if (!entry?.element || entry.disposed || entry.inputLocks.size) return;
  #|      entry.pendingCaretReveal = true;
  #|      schedule(entry);
  #|    };
  #|    const updateContext = entry => {
  #|      if (manager.active !== entry || entry.inputLocks.size || entry.state.readOnly || !manager.context || entry.compositionReplacement !== undefined) return;
  #|      const context = manager.context;
  #|      if (context.text !== entry.state.text) {
  #|        let start = 0;
  #|        while (start < context.text.length && start < entry.state.text.length && context.text[start] === entry.state.text[start]) start++;
  #|        let end = context.text.length;
  #|        let newEnd = entry.state.text.length;
  #|        while (end > start && newEnd > start && context.text[end - 1] === entry.state.text[newEnd - 1]) { end--; newEnd--; }
  #|        context.updateText(start, end, entry.state.text.slice(start, newEnd));
  #|      }
  #|      const start = Math.min(entry.state.anchor, entry.state.focus);
  #|      const end = Math.max(entry.state.anchor, entry.state.focus);
  #|      if (context.selectionStart !== start || context.selectionEnd !== end) context.updateSelection(start, end);
  #|      bounds(entry);
  #|    };
  #|    const finishComposition = entry => {
  #|      if (manager.composing && manager.owner === entry) {
  #|        manager.context.finishComposition?.();
  #|        if (!manager.composing) return;
  #|        const before=entry.compositionReplacement, text=manager.context.text;
  #|        entry.compositionReplacement=undefined;
  #|        manager.composing = false;
  #|        manager.owner = null;
  #|        entry.formats = [];
  #|        if(before!==undefined&&text&&text!==before)send(entry,'text',{start:0,end:before.length,text,anchor:text.length,focus:text.length});
  #|        send(entry, 'compositionend');
  #|        clearHighlight(imeName);
  #|      }
  #|    };
  #|    const attachContext = entry => {
  #|      if (manager.context.attach) manager.context.attach(entry.element);
  #|      else entry.element.editContext = manager.context;
  #|    };
  #|    const detachContext = entry => {
  #|      if (manager.context.detach) manager.context.detach(entry.element);
  #|      else entry.element.editContext = null;
  #|    };
  #|    const activate = (entry, focus = true) => {
  #|      if(entry.inputLocks.size)return;
  #|      if (manager.active === entry) {
  #|        if(!entry.state.readOnly&&manager.attached!==entry){manager.attached=entry;attachContext(entry);}
  #|        updateContext(entry);
  #|        if (focus && !entry.state.readOnly) manager.context.focus?.();
  #|        schedule(entry);
  #|        return;
  #|      }
  #|      const previous = manager.attached;
  #|      manager.active?.paintTouchHandles?.(false);
  #|      if (previous) finishComposition(previous);
  #|      manager.active?.syntax.focusBracket('', 0);
  #|      manager.active = entry;
  #|      manager.attached = null;
  #|      if (previous) {
  #|        clearBlockSelection(previous);
  #|        detachContext(previous);
  #|        const caret = previous.element.parentElement.querySelector('[data-blocks-caret]');
  #|        if (caret) caret.hidden = true;
  #|      }
  #|      clearHighlight(selectionName);
  #|      clearHighlight(imeName);
  #|      if (!entry.state.readOnly) {
  #|        manager.attached = entry;
  #|        attachContext(entry);
  #|        updateContext(entry);
  #|      }
  #|      schedule(entry);
  #|    };
  #|    const offsetAt = (entry, x, y, targetBlock = null) => {
  #|      const elementHit = document.elementFromPoint(x, y);
  #|      const empty = elementHit?.closest('[data-empty-inline-code]');
  #|      if (empty && entry.element.contains(empty)) {
  #|        const offset = emptyInlineCodeOffset(entry, empty);
  #|        if (entry.state.emptyInlineCodes.includes(offset)) return offset;
  #|      }
  #|      const formula = elementHit?.closest('[data-inline-math]');
  #|      if (formula && entry.element.contains(formula)) {
  #|        const block = formula.closest('[data-block-id]');
  #|        const leaf = entry.state.leaves.find(leaf => leaf.id === block?.dataset.blockId);
  #|        if (targetBlock && block !== targetBlock) return null;
  #|        if (leaf) {
  #|          const rect = formula.getBoundingClientRect();
  #|          const edge = x < rect.left + rect.width / 2 ? Number(formula.dataset.mathStart) : Number(formula.dataset.mathEnd);
  #|          return leaf.start + edge;
  #|        }
  #|      }
  #|      const hit=elementHit?.closest('[data-block-atomic]');
  #|      if(hit&&entry.element.contains(hit))return entry.state.leaves.find(leaf=>leaf.id===hit.dataset.blockId).start;
  #|      let position;
  #|      if (document.caretPositionFromPoint) { const p = document.caretPositionFromPoint(x, y); if (p) position = { node: p.offsetNode, offset: p.offset }; }
  #|      else { const p = document.caretRangeFromPoint(x, y); if (p) position = { node: p.startContainer, offset: p.startOffset }; }
  #|      const element = position?.node.nodeType === Node.TEXT_NODE ? position.node.parentElement : position?.node;
  #|      const block = element?.closest('[data-block-id]');
  #|      if (block && entry.element.contains(block) && (!targetBlock || block === targetBlock)) {
  #|        const leaf = entry.state.leaves.find(leaf => leaf.id === block.dataset.blockId);
  #|        if(leaf.is_atom)return leaf.start;
  #|        const prefix = document.createRange();
  #|        prefix.setStart(block, 0);
  #|        prefix.setEnd(position.node, position.offset);
  #|        if (!leaf.math_spans.length) return Math.min(leaf.start + prefix.toString().length, leaf.start + leaf.text.length);
  #|        const content = prefix.cloneContents();
  #|        content.querySelectorAll('[data-math-render]').forEach(target => target.remove());
  #|        return Math.min(leaf.start + content.textContent.length, leaf.start + leaf.text.length);
  #|      }
  #|      if (targetBlock) return null;
  #|      const blocks = leaves(entry).filter(element => !concealedLeaf(element));
  #|      let closest = blocks[0];
  #|      let distance = Infinity;
  #|      for (const candidate of blocks) {
  #|        const rect = candidate.getBoundingClientRect();
  #|        const d = y < rect.top ? rect.top - y : y > rect.bottom ? y - rect.bottom : 0;
  #|        if (d < distance) { closest = candidate; distance = d; }
  #|      }
  #|      const leaf = entry.state.leaves.find(leaf => leaf.id === closest?.dataset.blockId);
  #|      if (!leaf) return 0;
  #|      const rect = closest.getBoundingClientRect();
  #|      return leaf.start + (y > rect.bottom || x > rect.right ? leaf.text.length : 0);
  #|    };
  #|    const inlineCodeSideAt = (entry, offset, x, y) => {
  #|      const edge = inlineCodeBoundary(entry, offset);
  #|      if (!edge) return null;
  #|      const inside = inlineCodeCaretRect(entry, offset, edge, true);
  #|      const outside = inlineCodeCaretRect(entry, offset, edge, false);
  #|      if (!inside || !outside) return null;
  #|      const distance = rect => Math.hypot(rect.x - x, Math.max(rect.top - y, y - rect.bottom, 0));
  #|      return distance(inside) < distance(outside);
  #|    };
  #|    const emptyInlineCodeSideAt = (entry, offset, x) => {
  #|      const empty = emptyInlineCodeElement(entry, offset);
  #|      if (!empty) return null;
  #|      const rect = empty.getBoundingClientRect();
  #|      if (x >= rect.left && x <= rect.right) return 'inside';
  #|      return (x < rect.left) === (getComputedStyle(empty).direction !== 'rtl') ? 'before' : 'after';
  #|    };
  #|    const textDropAt = (entry, x, y, sourceIsCode) => {
  #|      const hit = document.elementFromPoint(x, y);
  #|      const block = hit?.closest('[data-block-id]');
  #|      if (!block || block.closest('[data-blocks-editor]') !== entry.element ||
  #|          foldedContent(block) || hit.closest('button, input, ' + codeChrome)) return null;
  #|      const leaf = entry.state.leaves.find(leaf => leaf.id === block.dataset.blockId);
  #|      if (!leaf || leaf.is_atom || Boolean(leaf.language) !== sourceIsCode || !matchesLeaf(block, leaf)) return null;
  #|      let offset = leaf.text.length ? offsetAt(entry, x, y, block) : leaf.start;
  #|      if (offset === null) return null;
  #|      for (const [start, end] of leaf.mention_spans) {
  #|        if (start < offset && offset < end) offset = offset - start < end - offset ? start : end;
  #|      }
  #|      const start = Math.min(entry.state.anchor, entry.state.focus);
  #|      const end = Math.max(entry.state.anchor, entry.state.focus);
  #|      if (start <= offset && offset <= end) return null;
  #|      const rects = range(entry, offset)?.getClientRects();
  #|      const distance = rect => Math.hypot(x - rect.x, Math.max(rect.top - y, y - rect.bottom, 0));
  #|      const after = rects?.length > 1 && distance(rects[rects.length - 1]) < distance(rects[0]);
  #|      const rect = caretRect(entry, offset, { offset, after }, inlineCodeSideAt(entry, offset, x, y));
  #|      return { block: leaf.id, offset: offset - leaf.start, text: leaf.text, rect };
  #|    };
  #|    const bindTextDrag = (entry, begin, options) => {
  #|      const { id, element } = entry;
  #|      const root = document.documentElement;
  #|      let drag = null;
  #|      let frame = 0;
  #|      const finish = (target = null) => {
  #|        const current = drag;
  #|        if (!current) return;
  #|        drag = null;
  #|        if (element.hasPointerCapture(current.pointer)) element.releasePointerCapture(current.pointer);
  #|        cancelAnimationFrame(frame);
  #|        clearHighlight(dragSourceName);
  #|        if (!current.preview) return;
  #|        current.preview.remove();
  #|        current.caret.remove();
  #|        current.chrome?.removeAttribute('data-dragging');
  #|        root.classList.remove('editor-is-dragging');
  #|        try {
  #|          if (target) current.drop(target.block, target.offset, target.text);
  #|        } finally {
  #|          current.releaseInput();
  #|        }
  #|      };
  #|      const targetAt = (x, y) => textDropAt(entry, x, y, drag.isCode);
  #|      const paint = () => {
  #|        if (!element.isConnected || entry.state.readOnly || entry.state.composing) { finish(); return; }
  #|        const { x, y, caret, preview, scrollport } = drag;
  #|        const box = scrollport?.getBoundingClientRect() ?? { left: 0, right: innerWidth, top: 0, bottom: innerHeight };
  #|        const scrolled = x >= box.left && x <= box.right && y >= box.top && y <= box.bottom &&
  #|          scrollAtEdge(entry, y, 48, 12);
  #|        if (drag.dirty || scrolled || drag.state !== entry.state) {
  #|          const target = targetAt(x, y);
  #|          caret.hidden = !target;
  #|          if (target) {
  #|            const { left, top, height } = target.rect;
  #|            Object.assign(caret.style, { left: left + 'px', top: top + 'px', height: height + 'px' });
  #|          }
  #|          preview.style.left = Math.max(8, Math.min(x + 14, innerWidth - preview.offsetWidth - 8)) + 'px';
  #|          preview.style.top = Math.max(8, Math.min(y + 12, innerHeight - preview.offsetHeight - 8)) + 'px';
  #|          drag.state = entry.state;
  #|          drag.dirty = false;
  #|        }
  #|        frame = requestAnimationFrame(paint);
  #|      };
  #|      const capture = { ...options, capture: true };
  #|      document.addEventListener('pointerdown', event => {
  #|        const handle = event.target.closest?.('[data-text-drag]');
  #|        if (handle?.dataset.textDrag !== id || handle.disabled || drag ||
  #|            !event.isPrimary || event.button !== 0 || entry.inputLocks.size ||
  #|            entry.state.readOnly || entry.state.composing || manager.composing ||
  #|            root.classList.contains('editor-is-dragging')) return;
  #|        const start = Math.min(entry.state.anchor, entry.state.focus);
  #|        const end = Math.max(entry.state.anchor, entry.state.focus);
  #|        const drop = begin(start, end);
  #|        if (typeof drop !== 'function') return;
  #|        const source = entry.state.leaves.find(leaf => start <= leaf.start + leaf.text.length);
  #|        event.preventDefault();
  #|        element.setPointerCapture(event.pointerId);
  #|        const text = entry.state.text.slice(start, Math.min(end, start + 120))
  #|          .replace(/[\uD800-\uDBFF]$/, '').replaceAll('\u2028', '\n');
  #|        drag = { pointer: event.pointerId, drop, isCode: Boolean(source?.language),
  #|          anchor: entry.state.anchor, focus: entry.state.focus,
  #|          originX: event.clientX, originY: event.clientY,
  #|          text: text + (end - start > 120 ? '…' : ''), scrollport: element.closest('[data-editor-scrollport]') };
  #|      }, capture);
  #|      document.addEventListener('pointermove', event => {
  #|        if (event.pointerId !== drag?.pointer) return;
  #|        if (!(event.buttons & 1)) { finish(); return; }
  #|        const { clientX: x, clientY: y } = event;
  #|        if (!drag.preview) {
  #|          if (Math.hypot(x - drag.originX, y - drag.originY) <= 6) return;
  #|          if (entry.state.readOnly || entry.state.composing || manager.composing || entry.inputLocks.size ||
  #|              entry.state.anchor !== drag.anchor || entry.state.focus !== drag.focus) { finish(); return; }
  #|          const preview = document.createElement('div');
  #|          preview.className = 'editor-drag-preview';
  #|          preview.dataset.dragPreview = 'text';
  #|          preview.setAttribute('aria-hidden', 'true');
  #|          preview.textContent = drag.text;
  #|          const caret = document.createElement('div');
  #|          caret.className = 'editor-text-drop-caret';
  #|          caret.setAttribute('aria-hidden', 'true');
  #|          caret.hidden = true;
  #|          const chrome = element.closest('[data-editor-ui]');
  #|          chrome?.setAttribute('data-dragging', '');
  #|          root.classList.add('editor-is-dragging');
  #|          replaceHighlight(dragSourceName, highlightRanges(
  #|            entry,
  #|            Math.min(drag.anchor, drag.focus),
  #|            Math.max(drag.anchor, drag.focus),
  #|          ));
  #|          document.body.append(preview, caret);
  #|          Object.assign(drag, { preview, caret, chrome, releaseInput: manager.suspendInput(id) });
  #|          frame = requestAnimationFrame(paint);
  #|        }
  #|        Object.assign(drag, { x, y, dirty: true });
  #|        event.preventDefault();
  #|      }, capture);
  #|      document.addEventListener('pointerup', event => {
  #|        if (event.pointerId !== drag?.pointer) return;
  #|        if (!drag.preview || entry.state.readOnly || entry.state.composing) { finish(); return; }
  #|        event.preventDefault();
  #|        event.stopImmediatePropagation();
  #|        finish(targetAt(event.clientX, event.clientY));
  #|      }, capture);
  #|      const cancelPointer = event => { if (event.pointerId === drag?.pointer) finish(); };
  #|      document.addEventListener('pointercancel', cancelPointer, capture);
  #|      element.addEventListener('lostpointercapture', cancelPointer, options);
  #|      window.addEventListener('keydown', event => {
  #|        if (drag && event.key === 'Escape') {
  #|          event.preventDefault();
  #|          event.stopImmediatePropagation();
  #|          finish();
  #|        }
  #|      }, capture);
  #|      const invalidate = () => { if (drag) drag.dirty = true; };
  #|      window.addEventListener('scroll', invalidate, { ...capture, passive: true });
  #|      window.addEventListener('resize', invalidate, options);
  #|      window.addEventListener('blur', () => finish(), options);
  #|      document.addEventListener('visibilitychange', () => { if (document.hidden) finish(); }, options);
  #|      return finish;
  #|    };
  #|    const visualRows = (entry, leaf) => {
  #|      const block = leafElement(entry, leaf.id), content = document.createRange();
  #|      content.selectNodeContents(block);
  #|      const toggle = block.querySelector(':scope > [data-heading-toggle]');
  #|      if (toggle) content.setEndBefore(toggle);
  #|      const rows = [];
  #|      for (const rect of [...content.getClientRects()].filter(rect => rect.height > 0).sort((a, b) => a.top - b.top)) {
  #|        const row = rows.find(row => Math.min(row.bottom, rect.bottom) - Math.max(row.top, rect.top) > Math.min(row.bottom - row.top, rect.height) / 2);
  #|        if (row) {
  #|          row.top = Math.min(row.top, rect.top); row.bottom = Math.max(row.bottom, rect.bottom);
  #|          row.left = Math.min(row.left, rect.left); row.right = Math.max(row.right, rect.right);
  #|        } else rows.push({top:rect.top, bottom:rect.bottom, left:rect.left, right:rect.right});
  #|      }
  #|      return rows.length ? rows : [caretRect(entry, leaf.start)];
  #|    };
  #|    const verticalTarget = (entry, focus, x, direction) => {
  #|      let index = entry.state.leaves.findIndex(leaf => focus <= leaf.start + leaf.text.length);
  #|      let leaf = entry.state.leaves[index];
  #|      let rows = visualRows(entry, leaf);
  #|      const caret = caretRect(entry, focus), center = (caret.top + caret.bottom) / 2;
  #|      let current = 0;
  #|      for (let i = 1; i < rows.length; i++) {
  #|        if (Math.abs((rows[i].top + rows[i].bottom) / 2 - center) < Math.abs((rows[current].top + rows[current].bottom) / 2 - center)) current = i;
  #|      }
  #|      let next = current + direction;
  #|      if (next < 0 || next >= rows.length) {
  #|        index += direction;
  #|        if (index < 0) return {offset:0, affinity:null};
  #|        if (index >= entry.state.leaves.length) return {offset:entry.state.text.length, affinity:null};
  #|        leaf = visibleLeaf(entry, index, direction);
  #|        if (!leaf) return {offset:focus, affinity:null};
  #|        rows = visualRows(entry, leaf);
  #|        next = direction < 0 ? rows.length - 1 : 0;
  #|      }
  #|      if (leaf.is_atom || previewFrame(leafElement(entry, leaf.id)) || !leaf.text.length) return {offset:leaf.start, affinity:null};
  #|      // Hit an actual adjacent visual row, never the margin between blocks.
  #|      const row = rows[next];
  #|      const hitX = Math.max(row.left, Math.min(x, row.right)), hitY = (row.top + row.bottom) / 2;
  #|      const offset = Math.max(leaf.start, Math.min(leaf.start + leaf.text.length, offsetAt(entry, hitX, hitY)));
  #|      // A soft-wrap boundary has two caret rectangles for one offset. Retain
  #|      // the chosen visual side locally without changing the shared selection.
  #|      const rects = range(entry, offset)?.getClientRects();
  #|      const distance = rect => Math.abs((rect.top + rect.bottom) / 2 - (row.top + row.bottom) / 2);
  #|      const after = rects?.length > 1 && distance(rects[rects.length - 1]) < distance(rects[0]);
  #|      return {offset, affinity:{offset, after}, insideCode:inlineCodeSideAt(entry, offset, hitX, hitY),
  #|        emptyCodeSide:emptyInlineCodeSideAt(entry, offset, hitX)};
  #|    };
  #|    const segments = (text, granularity) => [...new Intl.Segmenter(undefined, { granularity }).segment(text)];
  #|    const selectionUnit = (entry, x, y, granularity) => {
  #|      const offset = offsetAt(entry, x, y);
  #|      const leaf = entry.state.leaves.find(leaf => offset <= leaf.start + leaf.text.length) || entry.state.leaves.at(-1);
  #|      const start = leaf.start, end = start + leaf.text.length;
  #|      if (granularity === 'paragraph' || start === end) return {start, end};
  #|      if (leaf.math_spans.length) {
  #|        const formula = document.elementFromPoint(x, y)?.closest('[data-inline-math]');
  #|        if (formula?.closest('[data-block-id]') === leafElement(entry, leaf.id)) {
  #|          return {start: start + Number(formula.dataset.mathStart), end: start + Number(formula.dataset.mathEnd)};
  #|        }
  #|      }
  #|      // Hit testing returns a caret boundary. The right half of a glyph
  #|      // belongs to that glyph's word, not the segment after the caret.
  #|      const previous = offset > start && [...(range(entry, offset - 1, offset)?.getClientRects() || [])].some(rect => x >= rect.left && x < rect.right && y >= rect.top && y <= rect.bottom);
  #|      const local = Math.max(0, Math.min(leaf.text.length - 1, offset - start - (previous ? 1 : 0)));
  #|      const mention = leaf.mention_spans.find(([a,b])=>a<=start+local&&start+local<b);
  #|      if(mention)return {start:mention[0],end:mention[1]};
  #|      const part = segments(leaf.text, 'word').find(part => part.index <= local && part.index + part.segment.length > local);
  #|      return part ? {start:start + part.index, end:start + part.index + part.segment.length} : {start, end};
  #|    };
  #|    const step = (entry, offset, direction, word = false) => {
  #|      const text = entry.state.text;
  #|      const positions = segments(text, word ? 'word' : 'grapheme');
  #|      const before = direction < 0;
  #|      const next = before
  #|        ? positions.findLast(part => part.index < offset && (!word || part.isWordLike))?.index ?? 0
  #|        : positions.find(part => part.index >= offset && (!word || part.isWordLike));
  #|      const edge = before ? next : next ? next.index + next.segment.length : text.length;
  #|      for (const leaf of entry.state.leaves) {
  #|        for (const [start,end] of leaf.mention_spans) {
  #|          if ((start < edge && edge < end) || (before ? offset === end : offset === start)) {
  #|            return before ? start : end;
  #|          }
  #|        }
  #|        for (const [start,end] of leaf.math_spans) {
  #|          if ((start < edge && edge < end) || (before ? offset === end : offset === start)) {
  #|            return before ? start : end;
  #|          }
  #|        }
  #|      }
  #|      return edge;
  #|    };
  #|    const select = (entry, anchor, focus, { affinity = null, withinCell = true, insideCode = null, emptyCodeSide = null } = {}) => {
  #|      if(withinCell){
  #|        const anchorLeaf=entry.state.leaves.find(leaf=>anchor<=leaf.start+leaf.text.length),cell=leafElement(entry,anchorLeaf?.id)?.closest('[data-table-cell]');
  #|        if(cell){const inCell=entry.state.leaves.filter(leaf=>cell.contains(leafElement(entry,leaf.id)));if(inCell.length)focus=Math.max(inCell[0].start,Math.min(focus,inCell.at(-1).start+inCell.at(-1).text.length));}
  #|      }
  #|      entry.preferredX = null;
  #|      entry.caretAffinity = affinity;
  #|      // Safari's context menu can select rendered DOM text independently of
  #|      // our logical selection and the shadow textarea. Retire that native
  #|      // range when returning to editor navigation; custom highlights alone
  #|      // do not remove it. Leave selections in unrelated controls untouched.
  #|      const native = entry.element.ownerDocument.getSelection();
  #|      if (native && (entry.element.contains(native.anchorNode) || entry.element.contains(native.focusNode))) {
  #|        const point=entry.element.editContext?location(entry,focus):null;
  #|        if(point)native.collapse(point.node,point.offset);else native.removeAllRanges();
  #|      }
  #|      send(entry, 'select', { anchor, focus, inside_code: anchor === focus ? insideCode ?? undefined : undefined,
  #|        empty_code_side: anchor === focus ? emptyCodeSide ?? undefined : undefined });
  #|      // Keep the original code offset so reversing a cross-block selection
  #|      // can return to the word or caret where the gesture began.
  #|      entry.codeSelectionAnchor = anchor !== entry.state.anchor &&
  #|        entry.state.leaves.some(leaf => leaf.language && leaf.start <= anchor &&
  #|          anchor <= leaf.start + leaf.text.length) ? anchor : null;
  #|    };
  #|    const navigate = (entry, anchor, focus, options) => {
  #|      select(entry, anchor, focus, options);
  #|      requestCaretReveal(entry);
  #|    };
  #|    const crossInlineCodeBoundary = (entry, backwards) => {
  #|      const { anchor, focus, caretInCode } = entry.state;
  #|      const edge = anchor === focus && !entry.state.emptyInlineCodeSide ? inlineCodeBoundary(entry, focus) : null;
  #|      if (!edge || caretInCode !== (edge.atStart === backwards)) return false;
  #|      navigate(entry, focus, focus, { insideCode: !caretInCode });
  #|      return true;
  #|    };
  #|    const deleteEmptyInlineCode = (entry, backwards, repeat = false) => {
  #|      const side = entry.state.emptyInlineCodeSide;
  #|      if (side !== 'inside' && side !== 'selected' && side !== (backwards ? 'after' : 'before')) return false;
  #|      if (!repeat) send(entry, backwards ? 'backspace' : 'delete-forward');
  #|      return true;
  #|    };
  #|    const isPreview = (entry, leaf) => !!previewFrame(leafElement(entry, leaf?.id));
  #|    const isSelectedPreview = (entry, leaf) => {
  #|      if (!isPreview(entry, leaf)) return false;
  #|      const { anchor, focus, selectedCode } = entry.state;
  #|      return leaf.text.length === 0 ? selectedCode === leaf.id :
  #|        Math.min(anchor, focus) === leaf.start && Math.max(anchor, focus) === leaf.start + leaf.text.length;
  #|    };
  #|    const selectPreview = (entry, leaf) => {
  #|      select(entry, leaf.start, leaf.start + leaf.text.length);
  #|      if (!leaf.text.length) send(entry, 'select-empty-code');
  #|      requestCaretReveal(entry);
  #|    };
  #|    const deleteAtPreview = (entry, backwards, repeat = false) => {
  #|      const { anchor, focus, leaves } = entry.state;
  #|      const index = leaves.findIndex(leaf => focus <= leaf.start + leaf.text.length);
  #|      const current = leaves[index];
  #|      if (!current) return false;
  #|      const remove = leaf => send(entry, backwards ? 'backspace-mermaid' : 'delete-forward-mermaid', { text: leaf.id });
  #|      if (isSelectedPreview(entry, current)) {
  #|        if (!repeat) remove(current);
  #|        return true;
  #|      }
  #|      if (anchor !== focus) return false;
  #|      if (isPreview(entry, current)) {
  #|        selectPreview(entry, current);
  #|        return true;
  #|      }
  #|      const edge = backwards ? current.start : current.start + current.text.length;
  #|      const neighbor = leaves[index + (backwards ? -1 : 1)];
  #|      const element = leafElement(entry, neighbor?.id);
  #|      if (focus !== edge || !previewFrame(element) || foldedContent(element)) return false;
  #|      remove(neighbor);
  #|      return true;
  #|    };
  #|    const enterCommand = (entry, soft = false) => {
  #|      const { anchor, focus, leaves } = entry.state;
  #|      const leaf = leaves.find(leaf => focus <= leaf.start + leaf.text.length);
  #|      if (isPreview(entry, leaf) && (anchor === focus || isSelectedPreview(entry, leaf))) return 'exit-code';
  #|      return soft ? 'soft-enter' : 'enter';
  #|    };
  #|    const selectCodeContents = entry => {
  #|      const { anchor, focus, leaves, selectedCode } = entry.state;
  #|      const start = Math.min(anchor, focus), end = Math.max(anchor, focus);
  #|      const code = leaves.find(leaf => leaf.language && start >= leaf.start && end <= leaf.start + leaf.text.length);
  #|      if (!code) return false;
  #|      const codeEnd = code.start + code.text.length;
  #|      if (start === code.start && end === codeEnd) {
  #|        if (code.text.length || selectedCode === code.id) return false;
  #|        send(entry, 'select-empty-code');
  #|      } else {
  #|        select(entry, code.start, codeEnd);
  #|      }
  #|      return true;
  #|    };
  #|    const keydown = (entry, event) => {
  #|      if(entry.inputLocks.size){event.preventDefault();return;}
  #|      if(event.target.closest?.('a[data-block-link],[data-mention-id]'))return;
  #|      if(event.target.closest?.(codeChrome))return;
  #|      if(event.target.matches?.('[data-table-cell]'))return;
  #|      if(event.target.closest?.(".blocks-todo-control,.blocks-todo-due,.blocks-image button,[data-table-block-handle],[data-table-axis],[data-table-cell-select],[data-table-insert],[data-resize-column],[data-resize-row],[data-heading-toggle]"))return;
  #|      if (manager.active === entry && !entry.state.readOnly) manager.context.focus?.();
  #|      // WebKit can deliver an IME-handled keydown after compositionend.
  #|      if (event.isComposing || manager.composing || event.keyCode === 229) return;
  #|      const modifier = event.metaKey || event.ctrlKey;
  #|      const { anchor, focus, text } = entry.state;
  #|      const readOnly = isReadOnly(entry);
  #|      const start = Math.min(anchor, focus), end = Math.max(anchor, focus);
  #|      let command = null;
  #|      if (modifier && !event.altKey) {
  #|        const key = event.key.toLowerCase();
  #|        if (event.shiftKey && event.code === 'Digit8') command = 'bulleted-list';
  #|        if (event.shiftKey && event.code === 'Digit7') command = 'numbered-list';
  #|        if (key === 'a') {
  #|          event.preventDefault();
  #|          if (!event.repeat && (event.shiftKey || !selectCodeContents(entry))) {
  #|            select(entry, 0, text.length, {withinCell:false});
  #|          }
  #|          return;
  #|        }
  #|        if (key === 'b') command = 'bold';
  #|        if (key === 'i') command = 'italic';
  #|        if (key === 'u') command = 'underline';
  #|        if (event.shiftKey && key === 'x') command = 'strikethrough';
  #|        if (key === '`') command = 'code';
  #|        if (key === 'z') command = event.shiftKey ? 'redo' : 'undo';
  #|        if (key === 'y') command = 'redo';
  #|      }
  #|      if (command) { event.preventDefault(); if (!readOnly) send(entry, command); return; }
  #|      const codeLeaf = entry.state.leaves.find(leaf => leaf.language && focus >= leaf.start && focus <= leaf.start + leaf.text.length);
  #|      const focusedLeaf=entry.state.leaves.find(leaf=>focus>=leaf.start&&focus<=leaf.start+leaf.text.length);
  #|      const focusedElement=leafElement(entry,focusedLeaf?.id);
  #|      const focusedPreview = previewFrame(focusedElement);
  #|      const cell=focusedElement?.closest('[data-table-cell]');
  #|      if (modifier && !event.altKey && !event.shiftKey && event.key === 'Enter' &&
  #|          (focusedLeaf?.list || focusedElement?.closest('[data-list-content],[data-quote-id],[data-table-cell]')?.hasAttribute('data-list-content'))) {
  #|        event.preventDefault();
  #|        if (!readOnly && !event.repeat) send(entry, 'list-content-enter');
  #|        return;
  #|      }
  #|      if(cell&&modifier&&!event.altKey&&!event.shiftKey&&event.key==='Enter'){const leaf=leafElement(entry,entry.state.leaves.find(leaf=>focus<=leaf.start+leaf.text.length)?.id);if(leaf?.parentElement?.classList.contains('blocks-table-cell-content')){event.preventDefault();if(!readOnly)send(entry,'table-submit');return;}}
  #|      if(codeLeaf && !focusedPreview && !cell && !readOnly && !modifier && !event.altKey && event.key === "Tab"){ event.preventDefault(); send(entry,event.shiftKey?"outdent-code":"indent-code"); return; }
  #|      if(codeLeaf && !readOnly && modifier && event.key === "Enter"){ event.preventDefault(); send(entry,"exit-code"); return; }
  #|      if (event.key === 'Tab' && !modifier && !event.altKey && !readOnly) {
  #|        const selected = start === end
  #|          ? entry.state.leaves.filter(leaf => focus >= leaf.start && focus <= leaf.start + leaf.text.length)
  #|          : entry.state.leaves.filter(leaf => leaf.start < end && leaf.start + leaf.text.length >= start);
  #|        if (selected.length && selected.every(leaf => leaf.list)) {
  #|          event.preventDefault(); send(entry, event.shiftKey ? 'outdent-list' : 'indent-list'); return;
  #|        }
  #|      }
  #|      if(cell&&!modifier&&!event.altKey&&event.key==='Tab'){event.preventDefault();if(!readOnly)send(entry,event.shiftKey?'table-previous':'table-next');return;}
  #|      if (event.key === 'Enter') { event.preventDefault(); if (!readOnly) send(entry, enterCommand(entry, event.shiftKey)); return; }
  #|      if (event.key === 'Backspace' || event.key === 'Delete') {
  #|        event.preventDefault();
  #|        if (!readOnly) {
  #|          const backwards = event.key === 'Backspace';
  #|          if (deleteEmptyInlineCode(entry, backwards, event.repeat)) return;
  #|          if(backwards&&entry.state.selectedCode&&event.repeat)return;
  #|          if (backwards && !modifier && !event.altKey && !event.shiftKey && crossInlineCodeBoundary(entry, true)) return;
  #|          if (deleteAtPreview(entry, backwards, event.repeat)) return;
  #|          if(backwards&&anchor===0&&focus===0&&!codeLeaf&&!cell&&!modifier&&!event.altKey&&!event.shiftKey&&!event.repeat){send(entry,'backspace-start');return;}
  #|          const leaf = entry.state.leaves.find(leaf => focus === leaf.start);
  #|          if(start===end){
  #|            const index=entry.state.leaves.findIndex(leaf=>focus<=leaf.start+leaf.text.length),current=entry.state.leaves[index];
  #|            // Reveal a folded neighbor before a boundary edit can touch it.
  #|            const boundary=backwards?current.start:current.start+current.text.length;
  #|            if(focus===boundary){
  #|              const neighbor=entry.state.leaves[index+(backwards?-1:1)];
  #|              let hidden=foldedContent(leafElement(entry,neighbor?.id));
  #|              if(hidden){
  #|                for(let parent=foldedContent(hidden.parentElement);parent;parent=foldedContent(parent.parentElement))hidden=parent;
  #|                send(entry,'reveal-heading',{text:hidden.dataset.foldedContent});
  #|                return;
  #|              }
  #|            }
  #|            if(backwards&&current.is_atom&&focus===current.start+current.text.length){send(entry,'backspace');return;}
  #|            if(backwards&&focus===current.start&&entry.state.leaves[index-1]?.is_atom){send(entry,'backspace');return;}
  #|            if(!backwards&&focus===current.start+current.text.length&&entry.state.leaves[index+1]?.is_atom){send(entry,'delete-forward');return;}
  #|            if(!backwards&&focus===current.start+current.text.length){send(entry,'delete-forward');return;}
  #|          }
  #|          // Block-start behavior belongs to the MoonBit command planner.
  #|          if (backwards && start === end && leaf) { send(entry, 'backspace'); return; }
  #|          const from = start !== end ? start : backwards ? step(entry, focus, -1, modifier || event.altKey) : focus;
  #|          const to = start !== end ? end : backwards ? focus : step(entry, focus, 1, modifier || event.altKey);
  #|          send(entry, 'replace', { start: from, end: to, text: '' });
  #|        }
  #|        return;
  #|      }
  #|      if (['ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown', 'Home', 'End'].includes(event.key)) {
  #|        event.preventDefault();
  #|        const selectedAtom=entry.state.leaves.findIndex(leaf=>leaf===focusedLeaf&&isSelectedPreview(entry, leaf)||leaf.is_atom&&start===leaf.start&&end===leaf.start+1);
  #|        if(selectedAtom>=0&&!event.shiftKey&&event.key.startsWith('Arrow')){
  #|          const direction=['ArrowLeft','ArrowUp'].includes(event.key)?-1:1,next=visibleLeaf(entry,selectedAtom+direction,direction);
  #|          if (next) {
  #|            const at = direction < 0 ? next.start + next.text.length : next.start;
  #|            if (isPreview(entry, next)) selectPreview(entry, next);
  #|            else if (next.is_atom) navigate(entry, next.start, next.start + 1);
  #|            else navigate(entry, at, at);
  #|          }
  #|          return;
  #|        }
  #|        let next = focus;
  #|        let verticalX = null;
  #|        let affinity = null;
  #|        let insideCode = null;
  #|        let emptyCodeSide = null;
  #|        const backwards = event.key === 'ArrowLeft';
  #|        const horizontal = backwards || event.key === 'ArrowRight';
  #|        const paragraphEdge = horizontal && macOS && event.metaKey && !event.ctrlKey && !event.altKey;
  #|        const up = event.key === 'ArrowUp';
  #|        const navigationFocus = event.shiftKey && event.key.startsWith('Arrow') && wholeCodeBlock(codeLeaf, start, end)
  #|          ? codeLeaf.start + (backwards || up ? 0 : codeLeaf.text.length) : focus;
  #|        if (paragraphEdge) {
  #|          const paragraph = entry.state.leaves.find(leaf => navigationFocus <= leaf.start + leaf.text.length) || entry.state.leaves.at(-1);
  #|          next = paragraph.start + (backwards ? 0 : paragraph.text.length);
  #|          if (inlineCodeBoundary(entry, next)) insideCode = false;
  #|        } else if (horizontal) {
  #|          const side = entry.state.emptyInlineCodeSide;
  #|          if (side && !modifier && !event.altKey && !event.shiftKey) {
  #|            const leaving = backwards ? 'before' : 'after';
  #|            if (side !== leaving) {
  #|              const nextSide = side === 'inside' || side === 'selected' ? leaving : 'inside';
  #|              navigate(entry, focus, focus, {emptyCodeSide:nextSide});
  #|              return;
  #|            }
  #|          }
  #|          if (!modifier && !event.altKey && !event.shiftKey && crossInlineCodeBoundary(entry, backwards)) return;
  #|          next = !event.shiftKey && start !== end ? backwards ? start : end : step(entry, navigationFocus, backwards ? -1 : 1, modifier || event.altKey);
  #|          const edge = inlineCodeBoundary(entry, next);
  #|          if (edge) insideCode = next === focus && start === end ? entry.state.caretInCode : edge.atStart === backwards;
  #|          if (entry.state.emptyInlineCodes.includes(next)) emptyCodeSide = next === focus && side ? side : backwards ? 'after' : 'before';
  #|        } else if ((event.key === 'Home' || event.key === 'End') && modifier) {
  #|          next = event.key === 'Home' ? 0 : text.length;
  #|          if (inlineCodeBoundary(entry, next)) insideCode = false;
  #|        } else if (!matchesRender(entry)) {
  #|          // Input commits before rendering. Until geometry catches up, use
  #|          // logical block boundaries rather than measuring a stale/missing node.
  #|          const index=entry.state.leaves.findIndex(leaf=>focus<=leaf.start+leaf.text.length),line=entry.state.leaves[index];
  #|          if(event.key==='Home'||event.key==='End'){
  #|            next=line.start+(event.key==='End'?line.text.length:0);
  #|            if (inlineCodeBoundary(entry, next)) insideCode = false;
  #|          }
  #|          else{const direction=event.key==='ArrowUp'?-1:1,adjacent=visibleLeaf(entry,index+direction,direction);if(adjacent)next=adjacent.start+Math.min(focus-line.start,adjacent.text.length);}
  #|        } else {
  #|          const rect = caretRect(entry, navigationFocus);
  #|          const line = entry.state.leaves.find(leaf => focus <= leaf.start + leaf.text.length) || entry.state.leaves.at(-1);
  #|          if (event.key === 'Home' || event.key === 'End') {
  #|            const rows = visualRows(entry, line), center = rect.top + rect.height / 2;
  #|            const row = rows.reduce((best, row) => Math.abs((row.top + row.bottom) / 2 - center) < Math.abs((best.top + best.bottom) / 2 - center) ? row : best);
  #|            const home = event.key === 'Home';
  #|            if (home ? row === rows[0] : row === rows.at(-1)) {
  #|              next = line.start + (home ? 0 : line.text.length);
  #|              if (inlineCodeBoundary(entry, next)) insideCode = false;
  #|            } else {
  #|              const x = home ? row.left : row.right, y = (row.top + row.bottom) / 2;
  #|              next = offsetAt(entry, x, y);
  #|              insideCode = inlineCodeSideAt(entry, next, x, y);
  #|              emptyCodeSide = emptyInlineCodeSideAt(entry, next, x);
  #|            }
  #|          } else {
  #|            verticalX = entry.preferredX ?? rect.left;
  #|            const target = verticalTarget(entry, navigationFocus, verticalX, up ? -1 : 1);
  #|            next = target.offset; affinity = target.affinity;
  #|            insideCode = target.insideCode ?? null;
  #|            emptyCodeSide = target.emptyCodeSide ?? null;
  #|          }
  #|        }
  #|        const nextIndex=entry.state.leaves.findIndex(leaf=>next<=leaf.start+leaf.text.length);
  #|        const nextLeaf = entry.state.leaves[nextIndex];
  #|        const nextElement = leafElement(entry, nextLeaf?.id);
  #|        if (foldedContent(nextElement) || previewFrame(nextElement)) {
  #|          const direction=next<focus||next===focus&&['ArrowLeft','ArrowUp','Home'].includes(event.key)?-1:1;
  #|          const preview = previewFrame(nextElement);
  #|          if (preview && !foldedContent(nextElement)) {
  #|            const last = nextLeaf.start + nextLeaf.text.length;
  #|            if (!event.shiftKey) { selectPreview(entry, nextLeaf); return; }
  #|            next = direction > 0 ? last : nextLeaf.start;
  #|          } else {
  #|            const leaf = visibleLeaf(entry, nextIndex, direction);
  #|            const edge = leaf || visibleLeaf(entry, nextIndex, -direction);
  #|            if (edge) {
  #|              const useEnd = leaf ? direction < 0 : direction > 0;
  #|              next = edge.start + (useEnd ? edge.text.length : 0);
  #|            }
  #|          }
  #|          affinity=null;
  #|          insideCode=null;
  #|          emptyCodeSide=null;
  #|        }
  #|        if (!emptyCodeSide && entry.state.emptyInlineCodes.includes(next)) {
  #|          emptyCodeSide = event.key === 'End' || paragraphEdge && !backwards ? 'after' : 'before';
  #|        }
  #|        const atom=entry.state.leaves.find(leaf=>leaf.is_atom&&(next===leaf.start||next===leaf.start+1));
  #|        if(atom&&!event.shiftKey&&['ArrowLeft','ArrowRight','ArrowUp','ArrowDown'].includes(event.key)&&!(start===atom.start&&end===atom.start+1)){
  #|          navigate(entry, atom.start, atom.start + 1);
  #|        } else navigate(entry, event.shiftKey ? entry.codeSelectionAnchor ?? anchor : next, next, {affinity, insideCode, emptyCodeSide});
  #|        entry.preferredX = verticalX;
  #|      }
  #|    };
  #|    if (available()) {
  #|      manager.context = inputContext;
  #|      const context = manager.context;
  #|      context.addEventListener('textupdate', event => {
  #|        const entry = manager.composing ? manager.owner : manager.active;
  #|        if (!entry || entry.inputLocks.size || entry.state.readOnly || entry.compositionReplacement !== undefined) return;
  #|        if (isReadOnly(entry)) { updateContext(entry); return; }
  #|        const { anchor, focus, leaves } = entry.state;
  #|        const cursor = leaves.find(leaf => focus <= leaf.start + leaf.text.length);
  #|        const reveal = anchor === focus && isPreview(entry, cursor);
  #|        // Native EditContext can deliver software keyboard edits directly.
  #|        if (!manager.composing) {
  #|          const { updateRangeStart: from, updateRangeEnd: to, text } = event;
  #|          const matchesSelection = from === Math.min(anchor, focus) && to === Math.max(anchor, focus);
  #|          if (text === '\n' && matchesSelection && enterCommand(entry) === 'exit-code') {
  #|            send(entry, 'exit-code');
  #|            updateContext(entry);
  #|            return;
  #|          }
  #|          if (!text && to > from && (matchesSelection || anchor === focus && (to === focus || from === focus)) &&
  #|              deleteAtPreview(entry, to === focus)) {
  #|            updateContext(entry);
  #|            return;
  #|          }
  #|        }
  #|        clearHighlights();
  #|        send(entry, 'text', { start: event.updateRangeStart, end: event.updateRangeEnd, text: event.text, anchor: event.selectionStart, focus: event.selectionEnd });
  #|        if (reveal) send(entry, 'reveal-mermaid', { text: cursor.id });
  #|      });
  #|      context.addEventListener('command', event => { if (manager.active && !manager.active.inputLocks.size && !isReadOnly(manager.active)) send(manager.active, event.command); });
  #|      context.addEventListener('compositionstart', () => {
  #|        if(!manager.active||manager.active.inputLocks.size||isReadOnly(manager.active))return;
  #|        manager.owner = manager.active;
  #|        manager.composing = true;
  #|        manager.owner.syntax.focusBracket('', 0);
  #|        // A full selection across a table would remove structure. Keep preedit
  #|        // in the input context so cancelling never commits that removal.
  #|        const {text,anchor,focus,blockCount}=manager.owner.state;
  #|        if(blockCount>1&&Math.min(anchor,focus)===0&&Math.max(anchor,focus)===text.length&&manager.owner.element.querySelector('[data-table-id]'))manager.owner.compositionReplacement=text;
  #|        clearHighlights();
  #|        if (manager.owner) manager.owner.formats = [];
  #|        send(manager.owner, 'compositionstart');
  #|        if (manager.owner) schedule(manager.owner);
  #|      });
  #|      context.addEventListener('compositionend', () => finishComposition(manager.owner));
  #|      context.addEventListener('characterboundsupdate', event => {
  #|        const entry = manager.owner || manager.active;
  #|        if (!entry) return;
  #|        const rectangles = [];
  #|        for (let i = event.rangeStart; i < event.rangeEnd; i++) {
  #|          const rect = range(entry, i, Math.min(i + 1, entry.state.text.length))?.getClientRects()[0] || caretRect(entry, i);
  #|          rectangles.push(new DOMRect(rect.x, rect.y, rect.width, rect.height));
  #|        }
  #|        context.updateCharacterBounds(event.rangeStart, rectangles);
  #|      });
  #|      context.addEventListener('textformatupdate', event => {
  #|        const entry = manager.owner || manager.active;
  #|        if (!entry || entry.compositionReplacement !== undefined) return;
  #|        // Live DOM Ranges can expand when Rabbita replaces a text node.
  #|        // Retain offsets and rebuild after rendering instead of highlighting
  #|        // stale nodes (which WebKit may underline across the entire line).
  #|        entry.formats = event.getTextFormats().map(format => ({ rangeStart: format.rangeStart, rangeEnd: format.rangeEnd }));
  #|        schedule(entry);
  #|      });
  #|    }
  #|    manager.register = (id, initial, callback, clipboard, pasteImages, dropFiles, beginTextMove, syntax, bindPreviews, makeDropIndicator) => {
  #|      const entry = { id, syntax, pasteImages, state: JSON.parse(initial), callback, clipboard, plainPaste: false, element: null, disposed: false, frame: 0, attach: 0, preferredX: null, caretAffinity: null, formats: [], inputLocks:new Set(), inputRestore:null, keyboardEnabled:matchMedia('(max-width: 820px) and (pointer: coarse)').matches, keyboardVisible:false, keyboardViewportBaseline:0, keyboardViewportObserved:false };
  #|      manager.entries.set(id, entry);
  #|      syntax.sync(entry.state.leaves);
  #|      if (!available()) return entry;
  #|      const attach = () => {
  #|        if (entry.disposed) return;
  #|        const element = document.getElementById(id);
  #|        if (!element) { entry.attach = requestAnimationFrame(attach); return; }
  #|        entry.element = element;
  #|        const mobileKeyboard=matchMedia('(max-width: 820px) and (pointer: coarse)').matches;
  #|        entry.keyboardEnabled=!mobileKeyboard;
  #|        element.inputMode=mobileKeyboard?'none':'text';
  #|        if(inputContext.input)inputContext.input.inputMode=mobileKeyboard?'none':'text';
  #|        const disposePreviews = bindPreviews(element);
  #|        renderInlineMath(element);
  #|        entry.peerLayer = document.createElement('div');
  #|        entry.peerLayer.className = 'blocks-peer-layer';
  #|        entry.peerLayer.setAttribute('aria-hidden', 'true');
  #|        element.parentElement.append(entry.peerLayer);
  #|        entry.peerStyle = document.createElement('style');
  #|        entry.peerStyle.textContent = peerFills.map((fill, i) => `::highlight(ourdocs-peer-${entry.id}-${i}) { background-color: ${fill}; }`).join('\n');
  #|        document.head.append(entry.peerStyle);
  #|        const abort = new AbortController();
  #|        const options = { signal: abort.signal };
  #|        if (isWebKit) {
  #|          // WebKit skips custom highlights on user-select:none (webkit.org/b/278455).
  #|          // Allow paint on text blocks and cancel native selection at its source.
  #|          element.setAttribute('data-webkit-highlights', '');
  #|          element.addEventListener('selectstart', event => {
  #|            if (event.composedPath().some(node => node.hasAttribute?.('data-block-id'))) event.preventDefault();
  #|          }, options);
  #|        }
  #|        if (typeof dropFiles === 'function') {
  #|          const fileDrag = event => Array.from(event.dataTransfer?.types || []).includes('Files');
  #|          const indicator = makeDropIndicator();
  #|          let plan = null, point = null, refresh = 0;
  #|          const mutations = new MutationObserver(() => {
  #|            if (!plan || indicator.displayed()) return;
  #|            // A keyed render can move the document blocks past the slot.
  #|            if (!indicator.restore() || !indicator.displayed()) {
  #|              indicator.clear();
  #|              refreshAtPoint();
  #|            }
  #|          });
  #|          const clear = () => {
  #|            cancelAnimationFrame(refresh);
  #|            refresh = 0;
  #|            point = plan = null;
  #|            mutations.disconnect();
  #|            indicator.clear();
  #|          };
  #|          entry.clearFileDrop = clear;
  #|          const canDrop = () => !isReadOnly(entry) && !entry.state.composing && !manager.composing && !entry.inputLocks.size && matchesRender(entry);
  #|          const targetAt = (x, y) => {
  #|            let nearest = null, bestVertical = Infinity, bestHorizontal = Infinity;
  #|            for (const block of leaves(entry)) {
  #|              if (foldedContent(block)) continue;
  #|              const parent = block.parentElement;
  #|              const row = parent.matches('li') ? parent : null;
  #|              const anchor = row || block.closest('.blocks-code-container') || block;
  #|              const rect = (row ? block : anchor).getBoundingClientRect();
  #|              const clip = block.closest('.blocks-table-scroller')?.getBoundingClientRect();
  #|              if (!rect.height || clip && (x < clip.left || x > clip.right || rect.right <= clip.left || rect.left >= clip.right)) continue;
  #|              const horizontal = Math.max(rect.left - x, 0, x - rect.right);
  #|              const vertical = Math.max(rect.top - y, 0, y - rect.bottom);
  #|              if (vertical > bestVertical || vertical === bestVertical && horizontal >= bestHorizontal) continue;
  #|              bestVertical = vertical;
  #|              bestHorizontal = horizontal;
  #|              const after = y >= (rect.top + rect.bottom) / 2;
  #|              const placement = !vertical && !horizontal && block.hasAttribute('data-empty-paragraph') ? 'replace-empty' :
  #|                after && block.dataset.headingSection === 'collapsed' ? 'after-heading-section' : '';
  #|              nearest = { target: block.dataset.blockId, element: block, parent, anchor, anchorParent: anchor.parentElement, after, placement, scope: 'block' };
  #|            }
  #|            return nearest;
  #|          };
  #|          const dropAt = ({clientX: x, clientY: y}, geometryChanged = false) => {
  #|            if (!canDrop() || !element.contains(document.elementFromPoint(x, y))) { clear(); return null; }
  #|            // The slot shifts later blocks. Resolve new positions with that
  #|            // space removed, and keep the displayed target inside the slot.
  #|            if (!geometryChanged && indicator.containsPoint(x, y)) return plan;
  #|            indicator.clear();
  #|            return plan = targetAt(x, y);
  #|          };
  #|          const showAt = (position, geometryChanged) => {
  #|            const target = dropAt(position, geometryChanged);
  #|            if (target && !indicator.displayed()) indicator.show(target);
  #|            return target;
  #|          };
  #|          const refreshAtPoint = () => {
  #|            if (!point || refresh) return;
  #|            refresh = requestAnimationFrame(() => {
  #|              refresh = 0;
  #|              if (point) showAt(point, true);
  #|            });
  #|          };
  #|          window.addEventListener('scroll', refreshAtPoint, {...options, capture:true, passive:true});
  #|          window.addEventListener('resize', refreshAtPoint, options);
  #|          document.addEventListener('dragover', event => {
  #|            if (point && !element.contains(event.target)) clear();
  #|          }, {...options, capture:true});
  #|          element.addEventListener('dragover', event => {
  #|            if (!fileDrag(event)) return;
  #|            event.preventDefault();
  #|            if (!point) mutations.observe(element, {childList:true, subtree:true});
  #|            point = { clientX: event.clientX, clientY: event.clientY };
  #|            const scrolled = canDrop() && scrollAtEdge(entry, event.clientY, 36, 12);
  #|            const target = showAt(point, scrolled);
  #|            event.dataTransfer.dropEffect = target ? 'copy' : 'none';
  #|          }, options);
  #|          element.addEventListener('dragleave', event => {
  #|            if (!element.contains(event.relatedTarget) &&
  #|                (event.relatedTarget || event.target === element ||
  #|                 !element.contains(document.elementFromPoint(event.clientX, event.clientY)))) clear();
  #|          }, options);
  #|          element.addEventListener('drop', event => {
  #|            if (!fileDrag(event)) return;
  #|            event.preventDefault();
  #|            const target = dropAt(event, !!refresh), files = Array.from(event.dataTransfer.files);
  #|            clear();
  #|            if (target && files.length) dropFiles(target.target, target.after, target.placement, files);
  #|          }, options);
  #|          window.addEventListener('blur', clear, options);
  #|          document.addEventListener('dragend', clear, options);
  #|          document.addEventListener('drop', clear, options);
  #|          abort.signal.addEventListener('abort', clear, { once: true });
  #|        }
  #|        const handles = [...element.parentElement.querySelectorAll(':scope > [data-selection-handle]')];
  #|        let touchSelection = false, touchTap = null, lastTap = null, handleDrag = null;
  #|        const host = element.parentElement;
  #|        entry.paintTouchHandles = visible => {
  #|          const { anchor, focus, leaves } = entry.state;
  #|          if (anchor === focus) touchSelection = false;
  #|          const active = document.activeElement;
  #|          const show = visible && touchSelection && anchor !== focus &&
  #|            (active === element || handles.includes(active) || chromeOwnsFocus(entry));
  #|          if (!show) {
  #|            for (const handle of handles) handle.hidden = true;
  #|            return;
  #|          }
  #|          const offsets = [Math.min(anchor, focus), Math.max(anchor, focus)];
  #|          const base = host.getBoundingClientRect();
  #|          const viewport = element.closest('[data-editor-scrollport]')?.getBoundingClientRect();
  #|          const visual = window.visualViewport;
  #|          const left = Math.max(viewport?.left ?? 0, visual?.offsetLeft ?? 0);
  #|          const right = Math.min(viewport?.right ?? innerWidth, (visual?.offsetLeft ?? 0) + (visual?.width ?? innerWidth));
  #|          const top = Math.max(viewport?.top ?? 0, visual?.offsetTop ?? 0);
  #|          const bottom = Math.min(viewport?.bottom ?? innerHeight, (visual?.offsetTop ?? 0) + (visual?.height ?? innerHeight));
  #|          for (const handle of handles) {
  #|            const start = handle.dataset.selectionHandle === 'start';
  #|            const offset = offsets[start ? 0 : 1];
  #|            const leaf = leaves.find(leaf => offset <= leaf.start + leaf.text.length);
  #|            const block = leafElement(entry, leaf?.id);
  #|            if (!block || concealedLeaf(block) || leaf.is_atom) { handle.hidden = true; continue; }
  #|            const rect = caretRect(entry, offset, { offset, after: start }, null);
  #|            if (rect.left < left || rect.left > right || rect.top < top || rect.bottom + 10 > bottom ||
  #|                !codeCaretVisible(block, rect)) { handle.hidden = true; continue; }
  #|            let clipped = false;
  #|            for (let scroller = block.closest('.blocks-table-scroller'); scroller; scroller = scroller.parentElement.closest('.blocks-table-scroller')) {
  #|              const bounds = scroller.getBoundingClientRect();
  #|              if (rect.left < bounds.left || rect.left > bounds.right) clipped = true;
  #|            }
  #|            if (clipped) { handle.hidden = true; continue; }
  #|            handle.style.left = `${rect.left - base.left}px`;
  #|            handle.style.top = `${rect.bottom - base.top}px`;
  #|            handle.hidden = false;
  #|          }
  #|        };
  #|        const cancelTextDrag = bindTextDrag(entry, beginTextMove, options);
  #|        element.addEventListener('focus', () => { activate(entry); send(entry, 'focus'); }, options);
  #|        if (document.activeElement === element) { activate(entry); send(entry, 'focus'); }
  #|        const updateFocus = () => {
  #|            if(entry.disposed||entry.inputLocks.size)return;
  #|            if (document.activeElement === element || handles.includes(document.activeElement) || manager.context.ownsFocus?.(element)) return;
  #|            cancelTap();
  #|            stopHandle();
  #|            endSelection();
  #|            finishComposition(entry);
  #|            entry.syntax.focusBracket('', 0);
  #|            send(entry, 'blur');
  #|            if (manager.attached === entry) { detachContext(entry); manager.attached = null; }
  #|            const caret = element.parentElement?.querySelector('[data-blocks-caret]');
  #|            if (caret) caret.hidden = true;
  #|            // The toolbar and its forms still own this editor's selection.
  #|            // Preserve visible ranges while swatches receive keyboard focus.
  #|            if(chromeOwnsFocus(entry)){schedule(entry);return;}
  #|            clearBlockSelection(entry);
  #|            touchSelection = false;
  #|            entry.paintTouchHandles(false);
  #|            if (manager.active === entry) {
  #|              manager.active = null;
  #|              clearHighlight(selectionName);
  #|              clearHighlight(imeName);
  #|            }
  #|        };
  #|        // Focus retargets to the shadow host; wait for the new focus target.
  #|        element.addEventListener('blur', () => setTimeout(updateFocus,0), options);
  #|        // focusin already has a settled target. Record real focus loss now
  #|        // so a quick return cannot revive interrupted input before a timer.
  #|        document.addEventListener('focusin', () => {if(manager.active===entry)updateFocus();},options);
  #|        document.addEventListener('focusout', () => {if(manager.active===entry)setTimeout(updateFocus,0);},options);
  #|        document.addEventListener('pointerdown', event => {
  #|          const chrome=document.querySelector(`[data-editor-chrome="${id}"]`);
  #|          if(manager.active===entry&&!host.contains(event.target)&&!chrome?.contains(event.target))setTimeout(updateFocus,0);
  #|        },{...options,capture:true});
  #|        element.addEventListener('keydown', event => {
  #|          entry.plainPaste = (event.ctrlKey || event.metaKey) && event.shiftKey && (event.code === 'KeyV' || event.key.toLowerCase() === 'v');
  #|          keydown(entry, event);
  #|        }, options);
  #|        element.addEventListener('keyup', () => { entry.plainPaste = false; }, options);
  #|        // Handle input gestures from keyboards that do not send keydown.
  #|        element.addEventListener('beforeinput', event => {
  #|          if(entry.inputLocks.size){event.preventDefault();return;}
  #|          if (event.target !== element) return;
  #|          if (event.cancelable && !event.defaultPrevented &&
  #|              !isReadOnly(entry) && !manager.composing && !event.isComposing &&
  #|              ['deleteContentBackward', 'deleteContentForward'].includes(event.inputType)) {
  #|            const backwards = event.inputType === 'deleteContentBackward';
  #|            if (deleteEmptyInlineCode(entry, backwards) || backwards && crossInlineCodeBoundary(entry, true) || deleteAtPreview(entry, backwards)) {
  #|              event.preventDefault();
  #|              return;
  #|            }
  #|          }
  #|          if (event.inputType === 'insertParagraph' || event.inputType === 'insertLineBreak') {
  #|            event.preventDefault();
  #|            if (!isReadOnly(entry) && !manager.composing && !event.isComposing) send(entry, enterCommand(entry));
  #|          }
  #|        }, options);
  #|        // Pointer activation waits until release; keyboard activation does not use drag state.
  #|        let consumedLinkPress=false;
  #|        const openLink=link=>{
  #|          let url;try{url=new URL(link.href);}catch{return;}
  #|          if(['http:','https:','mailto:'].includes(url.protocol))window.open(url.href,'_blank','noopener,noreferrer');
  #|        };
  #|        const suppressCompositionControl = event => {
  #|          if (!(entry.state.composing || (manager.composing && manager.owner === entry))) return;
  #|          if (!event.target.closest?.('.blocks-todo-control, [data-heading-toggle]')) return;
  #|          event.preventDefault();
  #|          event.stopPropagation();
  #|        };
  #|        element.addEventListener('pointerdown', suppressCompositionControl, { ...options, capture: true });
  #|        element.addEventListener('click', suppressCompositionControl, { ...options, capture: true });
  #|        element.addEventListener('click', event => {
  #|          const panel = event.target.closest('[data-mermaid-preview]');
  #|          if (!panel || event.target.closest('button') || manager.composing || entry.inputLocks.size) return;
  #|          const source = panel.closest('[data-mermaid-layout="preview"]')?.querySelector('.blocks-code-block');
  #|          const leaf = source && entry.state.leaves.find(leaf => leaf.id === source.dataset.blockId);
  #|          if (!leaf) return;
  #|          const inputAlreadyFocused=manager.context?.ownsFocus?manager.context.ownsFocus(element):document.activeElement===element;
  #|          if(!inputAlreadyFocused)element.focus({ preventScroll: true });
  #|          activate(entry);
  #|          selectPreview(entry, leaf);
  #|        }, options);
  #|        element.addEventListener('click', event => {
  #|          const link=event.target.closest?.('a[data-block-link]');
  #|          if(!link)return;
  #|          if(event.detail>0){if(consumedLinkPress)event.preventDefault();return;}
  #|          if(event.isTrusted&&!entry.state.readOnly){event.preventDefault();openLink(link);}
  #|        }, options);
  #|        const copy = (event, cut) => {
  #|          event.preventDefault();
  #|          if(entry.inputLocks.size)return;
  #|          if (!event.clipboardData || manager.composing) return;
  #|          const exported = entry.clipboard(JSON.stringify({ kind: cut ? 'cut' : 'copy', internal: '', html: '', text: '', plain: false }));
  #|          if (!copyClipboard(event, exported)) return;
  #|          if (cut && !isReadOnly(entry)) {
  #|            const { anchor, focus } = entry.state;
  #|            send(entry, 'replace', { start: Math.min(anchor, focus), end: Math.max(anchor, focus) });
  #|          }
  #|        };
  #|        element.addEventListener('copy', event => copy(event, false), options);
  #|        element.addEventListener('cut', event => copy(event, true), options);
  #|        element.addEventListener('paste', event => {
  #|          event.preventDefault();
  #|          if (!event.clipboardData || entry.inputLocks.size || isReadOnly(entry) || manager.composing) return;
  #|          const internal = clipboardFragment(event);
  #|          const files = clipboardFiles(event);
  #|          const read = type => { const value = event.clipboardData.getData(type); return value.length <= 1048576 ? value : ''; };
  #|          const html = event.clipboardData.getData('text/html');
  #|          if(!internal&&!entry.plainPaste&&(html||files.length)&&entry.pasteImages(html,files)){entry.plainPaste=false;return;}
  #|          entry.clipboard(JSON.stringify({ kind: 'paste', internal: internal.length <= 1048576 ? internal : '',
  #|            html: read('text/html'), text: read('text/plain'), plain: entry.plainPaste }));
  #|          entry.plainPaste = false;
  #|        }, options);
  #|        const trailingHit = (x, y) => {
  #|          const rect = element.getBoundingClientRect(), style = getComputedStyle(element);
  #|          if (x < rect.left + parseFloat(style.paddingLeft) || x > rect.right - parseFloat(style.paddingRight) || y >= rect.bottom) return false;
  #|          const area = element.querySelector('[data-trailing-area]');
  #|          if (area) return y >= area.getBoundingClientRect().top && matchesRender(entry);
  #|          let last = leafElement(entry, entry.state.leaves.at(-1).id);
  #|          while (last?.parentElement && last.parentElement !== element) last = last.parentElement;
  #|          return !!last && y > last.getBoundingClientRect().bottom && matchesRender(entry);
  #|        };
  #|        const trailingAllowed = event => !entry.state.readOnly && !entry.state.composing && !manager.composing && !event.shiftKey && !event.ctrlKey && !event.metaKey && !event.altKey && !document.documentElement.classList.contains('editor-is-dragging');
  #|        let drag = null, mousePointer = null, touchMouseFocus = null;
  #|        entry.isSelectingWithMouse = () => drag?.mouse === true;
  #|        const endSelection = () => {
  #|          const finished = drag;
  #|          drag = null; mousePointer = null;
  #|          if (finished && element.hasPointerCapture(finished.id)) element.releasePointerCapture(finished.id);
  #|          if (finished?.mouse) element.dispatchEvent(new Event('ourdocs-mouse-selection-end', { bubbles: true }));
  #|        };
  #|        const beginSelection = (event, pointerId, clicks, capture = true) => {
  #|          if(entry.inputLocks.size)return;
  #|          const hit=event.target.closest?.('[data-block-atomic]');
  #|          const clickedAtom=hit&&element.contains(hit)?entry.state.leaves.find(leaf=>leaf.is_atom&&leaf.id===hit.dataset.blockId):null;
  #|          const link=event.target.closest?.('a[data-block-link]');
  #|          consumedLinkPress=!!link;
  #|          const marker = clicks === 1 && !event.shiftKey && !event.altKey && !event.ctrlKey && !event.metaKey
  #|            ? annotationAt(entry, event.target, event.clientX, event.clientY)
  #|            : null;
  #|          const trailing = clicks === 1 && trailingAllowed(event) && trailingHit(event.clientX, event.clientY);
  #|          const inputAlreadyFocused=manager.context?.ownsFocus?manager.context.ownsFocus(element):document.activeElement===element;
  #|          if(!inputAlreadyFocused)element.focus({ preventScroll: true });
  #|          activate(entry, !inputAlreadyFocused);
  #|          const offset = clickedAtom?.start??offsetAt(entry, event.clientX, event.clientY);
  #|          let anchor = event.shiftKey ? entry.codeSelectionAnchor ?? entry.state.anchor : offset;
  #|          let focus = offset;
  #|          const granularity = clicks >= 3 ? 'paragraph' : clicks === 2 ? 'word' : 'character';
  #|          const atom=entry.state.leaves.find(leaf=>leaf.is_atom&&offset===leaf.start);
  #|          if(atom&&!event.shiftKey){anchor=atom.start;focus=atom.start+1;}
  #|          if (!atom && granularity !== 'character') {
  #|            const unit = selectionUnit(entry, event.clientX, event.clientY, granularity);
  #|            anchor = unit.start; focus = unit.end;
  #|          }
  #|          drag = { anchor, end:focus, granularity, id:pointerId, mouse:event.type==='mousedown', atom:atom&&!event.shiftKey?atom:null, origin:{x:event.clientX,y:event.clientY}, moved:false, marker, trailing: trailing ? {x:event.clientX,y:event.clientY} : null,
  #|            link:link&&clicks===1&&!event.shiftKey&&!event.altKey&&!event.ctrlKey&&!event.metaKey&&!manager.composing&&!entry.state.composing?{href:link.getAttribute('href'),block:link.closest('[data-block-id]'),offset:link.dataset.blockLink}:null };
  #|          if (drag.mouse) element.dispatchEvent(new Event('ourdocs-mouse-selection-start', { bubbles: true }));
  #|          if (capture) element.setPointerCapture(pointerId);
  #|          if (!trailing) {
  #|            const insideCode = anchor === focus ? inlineCodeSideAt(entry, focus, event.clientX, event.clientY) : null;
  #|            const emptyCodeSide = anchor === focus ? emptyInlineCodeSideAt(entry, focus, event.clientX) : null;
  #|            select(entry, anchor, focus, {insideCode, emptyCodeSide});
  #|          }
  #|        };
  #|        const tapDistance = (event, tap) => Math.hypot(event.clientX - tap.x, event.clientY - tap.y);
  #|        const touchText = target => target.closest?.('[data-block-id]:not([data-block-atomic])');
  #|        const cancelTap = () => { touchTap = null; lastTap = null; };
  #|        const handleEnds = handle => {
  #|          const { anchor, focus } = entry.state;
  #|          const start = handle.dataset.selectionHandle === 'start';
  #|          return { start, moving: start ? Math.min(anchor, focus) : Math.max(anchor, focus),
  #|            fixed: start ? Math.max(anchor, focus) : Math.min(anchor, focus) };
  #|        };
  #|        const adjustHandle = (handle, offset) => {
  #|          const { start, moving, fixed } = handleEnds(handle);
  #|          const next = start ? Math.min(offset, step(entry, fixed, -1)) : Math.max(offset, step(entry, fixed, 1));
  #|          if (moving !== next) select(entry, fixed, next);
  #|        };
  #|        let handleFrame = 0;
  #|        const stopHandle = () => {
  #|          if (!handleDrag) return;
  #|          const { handle, id } = handleDrag;
  #|          handleDrag = null;
  #|          cancelAnimationFrame(handleFrame);
  #|          handleFrame = 0;
  #|          handle.removeAttribute('data-dragging');
  #|          if (handle.hasPointerCapture(id)) handle.releasePointerCapture(id);
  #|        };
  #|        const selectAtHandlePoint = (x, y) => {
  #|          const { handle, offsetX, offsetY } = handleDrag;
  #|          const visual = window.visualViewport;
  #|          const top = visual?.offsetTop ?? 0, left = visual?.offsetLeft ?? 0;
  #|          const hitX = Math.max(left, Math.min(left + (visual?.width ?? innerWidth) - 1, x - offsetX));
  #|          const hitY = Math.max(top, Math.min(top + (visual?.height ?? innerHeight) - 1, y - offsetY));
  #|          adjustHandle(handle, offsetAt(entry, hitX, hitY));
  #|        };
  #|        const moveHandle = () => {
  #|          const { x, y } = handleDrag;
  #|          const scrolled = scrollAtEdge(entry, y, 44, 12, window.visualViewport);
  #|          selectAtHandlePoint(x, y);
  #|          handleFrame = scrolled ? requestAnimationFrame(moveHandle) : 0;
  #|        };
  #|        for (const handle of handles) {
  #|          handle.addEventListener('pointerdown', event => {
  #|            if (!event.isPrimary || event.button !== 0 || handle.hidden || handleDrag || entry.inputLocks.size) return;
  #|            event.preventDefault();
  #|            const { start, moving } = handleEnds(handle);
  #|            const rect = caretRect(entry, moving, { offset: moving, after: start }, null);
  #|            handleDrag = { handle, id: event.pointerId, x: event.clientX, y: event.clientY,
  #|              offsetX: event.clientX - rect.left, offsetY: event.clientY - (rect.top + rect.bottom) / 2 };
  #|            handle.setPointerCapture(event.pointerId);
  #|          }, options);
  #|          handle.addEventListener('pointermove', event => {
  #|            if (handleDrag?.id !== event.pointerId) return;
  #|            handleDrag.x = event.clientX;
  #|            handleDrag.y = event.clientY;
  #|            handle.dataset.dragging = '';
  #|            if (!handleFrame) handleFrame = requestAnimationFrame(moveHandle);
  #|          }, options);
  #|          handle.addEventListener('pointerup', event => {
  #|            if (handleDrag?.id !== event.pointerId) return;
  #|            if (handle.hasAttribute('data-dragging')) selectAtHandlePoint(event.clientX, event.clientY);
  #|            stopHandle();
  #|          }, options);
  #|          for (const name of ['pointercancel', 'lostpointercapture']) {
  #|            handle.addEventListener(name, event => { if (handleDrag?.id === event.pointerId) stopHandle(); }, options);
  #|          }
  #|          handle.addEventListener('keydown', event => {
  #|            if (event.key !== 'ArrowLeft' && event.key !== 'ArrowRight') return;
  #|            event.preventDefault();
  #|            adjustHandle(handle, step(entry, handleEnds(handle).moving, event.key === 'ArrowLeft' ? -1 : 1));
  #|          }, options);
  #|        }
  #|        document.addEventListener('pointerdown', event => {
  #|          if (event.pointerType === 'touch' && !event.isPrimary) { cancelTap(); stopHandle(); }
  #|        }, { ...options, capture: true });
  #|        element.addEventListener('pointerdown', event => {
  #|          consumedLinkPress=false;
  #|          if(event.target.closest?.('.blocks-image button,.blocks-attachment button,.blocks-todo-control,.blocks-todo-due,[data-heading-toggle],[data-table-block-handle]'))return;
  #|          if(event.target.closest?.(codeChrome))return;
  #|          if (event.button !== 0) return;
  #|          if (event.pointerType === 'touch') {
  #|            // A swipe can start on text. Leave focus and selection alone until a tap ends.
  #|            mousePointer = null;
  #|            if (event.isPrimary && !entry.inputLocks.size) {
  #|              touchMouseFocus=entry.keyboardEnabled?performance.now()+700:0;
  #|              touchTap = { id: event.pointerId, x: event.clientX, y: event.clientY, time: event.timeStamp };
  #|            }
  #|            return;
  #|          }
  #|          cancelTap();
  #|          touchSelection = false;
  #|          entry.paintTouchHandles(false);
  #|          // pointerdown.detail is zero. Keep mouse compatibility events so
  #|          // mousedown supplies the platform's native multi-click count.
  #|          if (event.pointerType === 'mouse') { mousePointer = event.pointerId; return; }
  #|          event.preventDefault();
  #|          beginSelection(event, event.pointerId, 1);
  #|        }, options);
  #|        element.addEventListener('mousedown', event => {
  #|          if(event.target.closest?.('.blocks-image button,.blocks-attachment button,.blocks-todo-control,.blocks-todo-due,[data-heading-toggle],[data-table-block-handle]'))return;
  #|          if(event.target.closest?.(codeChrome))return;
  #|          if(touchMouseFocus&&performance.now()<touchMouseFocus&&entry.keyboardEnabled){event.preventDefault();touchMouseFocus=0;return;}
  #|          touchMouseFocus=0;
  #|          if (event.button !== 0 || mousePointer === null) return;
  #|          event.preventDefault();
  #|          beginSelection(event, mousePointer, event.detail);
  #|          mousePointer = null;
  #|        }, options);
  #|        element.addEventListener('pointermove', event => {
  #|          if (event.pointerId === touchTap?.id && tapDistance(event, touchTap) > 9) {
  #|            cancelTap();
  #|            touchMouseFocus=0;
  #|          }
  #|          element.toggleAttribute('data-trailing-hover', !event.buttons && trailingAllowed(event) && trailingHit(event.clientX,event.clientY));
  #|          element.toggleAttribute('data-annotation-hover', !event.buttons && !!annotationAt(entry, event.target, event.clientX, event.clientY));
  #|          if (!drag || event.pointerId !== drag.id) return;
  #|          if (!(event.buttons & 1)) { endSelection(); return; }
  #|          if (drag.marker && Math.hypot(event.clientX - drag.origin.x, event.clientY - drag.origin.y) > 4) drag.marker = null;
  #|          if(drag.link&&(Math.hypot(event.clientX-drag.origin.x,event.clientY-drag.origin.y)>4||offsetAt(entry,event.clientX,event.clientY)!==drag.anchor))drag.link=null;
  #|          if (drag.trailing) {
  #|            if (Math.hypot(event.clientX-drag.trailing.x,event.clientY-drag.trailing.y) <= 4) return;
  #|            drag.trailing = null;
  #|          }
  #|          if(drag.atom){
  #|            if(!drag.moved&&Math.hypot(event.clientX-drag.origin.x,event.clientY-drag.origin.y)<=4)return;
  #|            drag.moved=true;
  #|            const offset=offsetAt(entry,event.clientX,event.clientY),atom=drag.atom;
  #|            if(offset<atom.start)select(entry,atom.start+1,offset);
  #|            else select(entry,atom.start,Math.max(atom.start+1,offset));
  #|          }
  #|          else if (drag.granularity === 'character') select(entry, drag.anchor, offsetAt(entry, event.clientX, event.clientY));
  #|          else {
  #|            const unit = selectionUnit(entry, event.clientX, event.clientY, drag.granularity);
  #|            if (unit.start < drag.anchor) select(entry, drag.end, unit.start);
  #|            else select(entry, drag.anchor, Math.max(drag.end, unit.end));
  #|          }
  #|          scrollAtEdge(entry, event.clientY, 30, 18);
  #|        }, options);
  #|        element.addEventListener('pointerleave', () => {
  #|          element.removeAttribute('data-trailing-hover');
  #|          element.removeAttribute('data-annotation-hover');
  #|        }, options);
  #|        element.addEventListener('pointerup', event => {
  #|          if (event.pointerType === 'touch') {
  #|            const tap = touchTap;
  #|            if (tap?.id !== event.pointerId) return;
  #|            touchTap = null;
  #|            if (tapDistance(event, tap) > 9 || event.timeStamp - tap.time > 500 || entry.inputLocks.size) {
  #|              cancelTap();
  #|              return;
  #|            }
  #|            const target = touchText(event.target);
  #|            const text = target && !event.target.closest('a[data-block-link]');
  #|            const doubleTap = text && lastTap?.block === target.dataset.blockId &&
  #|              event.timeStamp - lastTap.time <= 300 && tapDistance(event, lastTap) <= 24;
  #|            lastTap = text && !doubleTap ? { ...tap, time: event.timeStamp, block: target.dataset.blockId } : null;
  #|            touchSelection = !!doubleTap;
  #|            element.dispatchEvent(new CustomEvent('ourdocs-touch-tap', {
  #|              bubbles: true,
  #|              detail: event.target.closest('[data-table-cell]'),
  #|            }));
  #|            beginSelection(event, event.pointerId, doubleTap ? 2 : 1, false);
  #|            if(entry.keyboardEnabled)requestCaretReveal(entry);
  #|            schedule(entry);
  #|          }
  #|          if (event.pointerId !== drag?.id && event.pointerId !== mousePointer) return;
  #|          const append = drag?.trailing && trailingAllowed(event) && trailingHit(event.clientX,event.clientY) && Math.hypot(event.clientX-drag.trailing.x,event.clientY-drag.trailing.y) <= 4;
  #|          const link=drag?.link,hit=link&&document.elementFromPoint(event.clientX,event.clientY)?.closest('a[data-block-link]');
  #|          const open=hit&&element.contains(hit)&&hit.closest('[data-block-id]')?.dataset.blockId===link.block?.dataset.blockId&&hit.dataset.blockLink===link.offset&&hit.getAttribute('href')===link.href&&Math.hypot(event.clientX-drag.origin.x,event.clientY-drag.origin.y)<=4&&event.isTrusted;
  #|          const marker = drag?.marker && event.isTrusted &&
  #|            Math.hypot(event.clientX - drag.origin.x, event.clientY - drag.origin.y) <= 4 &&
  #|            annotationAt(entry, document.elementFromPoint(event.clientX, event.clientY), event.clientX, event.clientY) === drag.marker
  #|            ? drag.marker : null;
  #|          endSelection();
  #|          if (append) { element.removeAttribute('data-trailing-hover'); send(entry, 'trailing-paragraph'); }
  #|          if (marker) element.dispatchEvent(new CustomEvent('ourdocs-annotation-open', { bubbles: true, detail: marker }));
  #|          if(open){
  #|            if(event.pointerType==='touch'&&!entry.state.readOnly)hit.dispatchEvent(new Event('ourdocs-link-reveal',{bubbles:true}));
  #|            openLink(hit);
  #|          }
  #|        }, options);
  #|        for (const name of ['pointercancel', 'lostpointercapture']) element.addEventListener(name, event => {
  #|          if (event.pointerId === touchTap?.id) cancelTap();
  #|          if (event.pointerId === drag?.id || event.pointerId === mousePointer) endSelection();
  #|        }, options);
  #|        const resize = new ResizeObserver(() => {
  #|          schedule(entry);
  #|        });
  #|        resize.observe(element);
  #|        const editorScrollport=element.closest('[data-editor-scrollport]');
  #|        if(editorScrollport)resize.observe(editorScrollport);
  #|        const mutation = new MutationObserver(records => {
  #|          renderInlineMath(element);
  #|          if(records.every(record=>{
  #|            if(record.target.parentElement?.closest('.blocks-code-gutter')||record.target.closest?.('.blocks-code-gutter'))return true;
  #|            // The selector is transient chrome outside the keyed cell content.
  #|            return record.type==='childList'&&[...record.addedNodes,...record.removedNodes]
  #|              .every(node=>node.matches?.('[data-table-cell-select]'));
  #|          }))return;
  #|          if (entry.annotationMarkers?.length) entry.annotationMarkersDirty = true;
  #|          entry.syntax.schedule();
  #|          // Selection-dependent views may replace equivalent DOM nodes. Rebind
  #|          // their StaticRanges before the next paint without emptying a live
  #|          // drag selection; unmatched text still follows paint's stale guard.
  #|          if (manager.active === entry) paint(entry);
  #|          else schedule(entry);
  #|        });
  #|        mutation.observe(element, { childList: true, subtree: true, characterData: true, attributeFilter: ['data-folded-content'] });
  #|        window.addEventListener('scroll', () => { if (touchTap) cancelTap(); entry.syntax.schedule(); schedule(entry); }, { ...options, capture: true });
  #|        const resizeViewport = () => {
  #|          // Let the last line scroll above a software keyboard even when the
  #|          // document pane still occupies the full layout viewport.
  #|          const viewport = window.visualViewport;
  #|          const pane = element.closest('[data-editor-scrollport]');
  #|          const covered = pane && viewport?.scale === 1
  #|            ? Math.max(0, Math.min(innerHeight, pane.getBoundingClientRect().bottom) - viewport.offsetTop - viewport.height) : 0;
  #|          if (covered) {
  #|            host.style.setProperty('--blocks-viewport-inset', covered + 'px');
  #|            if (document.activeElement === element || manager.context?.ownsFocus?.(element)) {
  #|              requestAnimationFrame(() => requestCaretReveal(entry));
  #|            }
  #|          } else host.style.removeProperty('--blocks-viewport-inset');
  #|          schedule(entry);
  #|        };
  #|        window.visualViewport?.addEventListener('resize', resizeViewport, options);
  #|        window.visualViewport?.addEventListener('scroll', () => schedule(entry), options);
  #|        window.addEventListener('resize', () => { entry.syntax.schedule(); schedule(entry); }, options);
  #|        window.addEventListener('blur', () => { cancelTap(); stopHandle(); endSelection(); send(entry, 'blur'); schedule(entry); }, options);
  #|        window.addEventListener('focus', () => { if (document.activeElement === element) send(entry, 'focus'); schedule(entry); }, options);
  #|        document.addEventListener('visibilitychange', () => {
  #|          if (document.hidden) { cancelTap(); stopHandle(); endSelection(); }
  #|          send(entry, document.hidden || document.activeElement !== element ? 'blur' : 'focus');
  #|          schedule(entry);
  #|        }, options);
  #|        const toolbar = element.closest('[data-editor-panel]')?.querySelector('[data-editor-toolbar]');
  #|        toolbar?.addEventListener('mousedown', event => { if (event.target.closest('button')) event.preventDefault(); }, options);
  #|        entry.cleanup = () => { cancelTextDrag(); stopHandle(); endSelection(); abort.abort(); resize.disconnect(); mutation.disconnect(); disposePreviews(); };
  #|        resizeViewport();
  #|      };
  #|      entry.attach = requestAnimationFrame(attach);
  #|      return entry;
  #|    };
  #|    manager.sync = (id, raw) => {
  #|      const entry = manager.entries.get(id);
  #|      if (!entry || entry.disposed) return;
  #|      const wasReadonly = entry.state.readOnly;
  #|      const next = JSON.parse(raw);
  #|      if (entry.annotationMarkers?.length && (entry.state.text !== next.text || entry.state.composing !== next.composing)) {
  #|        entry.annotationMarkersDirty = true;
  #|      }
  #|      if (entry.state.text !== next.text) { entry.caretAffinity = null; entry.preferredX = null; }
  #|      const selectionChanged = entry.state.anchor !== next.anchor || entry.state.focus !== next.focus || next.caretInCode !== entry.state.caretInCode ||
  #|        next.emptyInlineCodeSide !== entry.state.emptyInlineCodeSide;
  #|      if (selectionChanged || entry.state.text !== next.text || entry.state.readOnly !== next.readOnly) {
  #|        entry.codeSelectionAnchor = null;
  #|        // A newer selection or peer edit supersedes an unpainted request.
  #|        entry.pendingCaretReveal = false;
  #|      }
  #|      if (manager.active === entry && (entry.state.text !== next.text || selectionChanged && (next.anchor === next.focus || manager.composing))) clearHighlights();
  #|      entry.state = next;
  #|      if (next.readOnly || next.composing) entry.clearFileDrop?.();
  #|      if(entry.inputLocks.size&&entry.element)entry.element.contentEditable='false';
  #|      entry.syntax.sync(next.leaves);
  #|      entry.suspendPeers = next.composing;
  #|      if(next.readOnly || next.composing){entry.element?.removeAttribute('aria-controls');entry.element?.removeAttribute('aria-expanded');entry.element?.removeAttribute('aria-activedescendant');}
  #|      if (!entry.element) return;
  #|      if (manager.active === entry && wasReadonly !== entry.state.readOnly) {
  #|        finishComposition(entry);
  #|        if (entry.state.readOnly) { detachContext(entry); manager.attached = null; }
  #|        else { manager.attached = entry; attachContext(entry); }
  #|      }
  #|      updateContext(entry);
  #|      // Selection-only input already targets the current DOM. Replace its
  #|      // ranges now rather than leaving the old range until a later frame.
  #|      if (manager.active === entry && selectionChanged && matchesRender(entry)) paint(entry);
  #|      else schedule(entry);
  #|    };
  #|    manager.annotate = (id, block, start, end, text, jump, covered = 0) => {
  #|      const entry = manager.entries.get(id);
  #|      if (!entry || entry.disposed) return;
  #|      const previous = entry.annotation;
  #|      if (!block && !previous || previous?.block === block && previous.start === start &&
  #|          previous.end === end && previous.text === text && previous.jump === jump &&
  #|          previous.covered === covered) return;
  #|      entry.annotation = block ? { block, start, end, text, jump, covered } : null;
  #|      schedule(entry);
  #|    };
  #|    manager.annotateMarkers = (id, raw) => {
  #|      const entry = manager.entries.get(id);
  #|      if (!entry || entry.disposed || (entry.annotationMarkersRaw ?? '[]') === raw) return;
  #|      entry.annotationMarkersRaw = raw;
  #|      entry.annotationMarkers = JSON.parse(raw);
  #|      entry.annotationMarkersDirty = true;
  #|      entry.element?.removeAttribute('data-annotation-hover');
  #|      schedule(entry);
  #|    };
  #|    manager.visibleAnnotations = (id, covered = 0) => {
  #|      const entry = manager.entries.get(id);
  #|      const surface = entry?.element;
  #|      const viewport = surface?.closest('[data-editor-scrollport]');
  #|      if (!viewport || !entry.annotationTargets?.size) return [];
  #|      const clip = viewport.getBoundingClientRect();
  #|      const left = clip.left + viewport.clientLeft, top = clip.top + viewport.clientTop;
  #|      const frame = { left, top, right: left + viewport.clientWidth, bottom: top + viewport.clientHeight - covered };
  #|      const visible = [];
  #|      for (const [block, markers] of entry.annotationTargets) {
  #|        if (!block.isConnected || foldedContent(block)) continue;
  #|        const box = block.getBoundingClientRect();
  #|        if (box.bottom <= frame.top || box.top >= frame.bottom) continue;
  #|        const bounds = annotationBounds(block, surface, frame);
  #|        for (const marker of markers) {
  #|          for (const rect of marker.range.getClientRects()) {
  #|            if (Math.min(rect.right, bounds.right) <= Math.max(rect.left, bounds.left) ||
  #|                Math.min(rect.bottom, bounds.bottom) <= Math.max(rect.top, bounds.top)) continue;
  #|            visible.push({ id: marker.id, start: marker.start, top: rect.top });
  #|            break;
  #|          }
  #|        }
  #|      }
  #|      return visible.sort((a, b) => a.top - b.top || a.start - b.start).map(marker => marker.id);
  #|    };
  #|    manager.geometry = (id, offset) => {
  #|      const entry = manager.entries.get(id);
  #|      if (!entry?.element || entry.disposed || !matchesRender(entry)) return null;
  #|      const {anchor, focus} = entry.state;
  #|      const rect = Number.isInteger(offset) ? caretRect(entry, offset, null) :
  #|        anchor === focus ? caretRect(entry, focus) : range(entry, Math.min(anchor,focus), Math.max(anchor,focus))?.getBoundingClientRect();
  #|      return rect && {left:rect.left,top:rect.top,right:rect.right,bottom:rect.bottom};
  #|    };
  #|    manager.suspendPeers = id => { const entry = manager.entries.get(id); if (entry) { entry.suspendPeers = true; clearPeers(entry); } };
  #|    manager.finish = id => { const entry = manager.entries.get(id); if (entry) finishComposition(entry); };
  #|    manager.scrollAtEdge = (id, y, inset, step) => scrollAtEdge(manager.entries.get(id), y, inset, step);
  #|    manager.focus = id => { const entry = manager.entries.get(id); if (!entry?.element || entry.inputLocks.size) return; entry.element.focus({ preventScroll: true }); activate(entry); };
  #|    manager.toggleKeyboard = id => {
  #|      const entry=manager.entries.get(id);if(!entry?.element||entry.inputLocks.size||isReadOnly(entry))return;
  #|      const open=!entry.keyboardEnabled;entry.keyboardEnabled=open;
  #|      entry.keyboardViewportBaseline=open?(window.visualViewport?.height??document.documentElement.clientHeight):0;
  #|      entry.keyboardViewportObserved=false;
  #|      if(!open)entry.keyboardVisible=false;
  #|      const mode=open?'text':'none',contextInput=manager.context?.input;
  #|      entry.element.inputMode=mode;if(contextInput)contextInput.inputMode=mode;
  #|      const root=document.querySelector(`[data-editor-chrome="${id}"]`);if(root)root.dataset.mobileKeyboardOpen=String(open);
  #|      contextInput?.input?.blur();entry.element.blur();manager.focus(id);
  #|      if(open&&contextInput?.input)contextInput.input.focus({preventScroll:true});
  #|      if(open)requestCaretReveal(entry);
  #|      if(open)globalThis.navigator?.virtualKeyboard?.show?.();else globalThis.navigator?.virtualKeyboard?.hide?.();
  #|      document[Symbol.for('ourdocs.chrome.position.v1')]?.get(id)?.place();
  #|    };
  #|    manager.keyboardViewport = (id, visible) => {
  #|      const entry=manager.entries.get(id);if(!entry?.element)return;
  #|      const wasVisible=!!entry.keyboardVisible;entry.keyboardVisible=visible;
  #|      if(visible&&!wasVisible&&(document.activeElement===entry.element||manager.context?.ownsFocus?.(entry.element)))requestCaretReveal(entry);
  #|      if(visible||!wasVisible||!entry.keyboardEnabled)return;
  #|      entry.keyboardEnabled=false;entry.element.inputMode='none';if(manager.context?.input)manager.context.input.inputMode='none';
  #|      const root=document.querySelector(`[data-editor-chrome="${id}"]`);if(root)root.dataset.mobileKeyboardOpen='false';
  #|      root?.dispatchEvent(new CustomEvent('ourdocs-mobile-keyboard',{detail:false}));
  #|    };
  #|    manager.revealCaret = id => requestCaretReveal(manager.entries.get(id));
  #|    manager.selectCodeContents = id => {
  #|      const entry = manager.entries.get(id);
  #|      return !!entry && selectCodeContents(entry);
  #|    };
  #|    manager.selectAll = id => {const entry=manager.entries.get(id);if(!entry?.element||entry.inputLocks.size||manager.composing)return;manager.focus(id);select(entry,0,entry.state.text.length,{withinCell:false});};
  #|    // Pointer editing owns an input lease, not a hidden caret. Releasing the
  #|    // last lease restores platform input without changing logical selection.
  #|    manager.suspendInput = id => {
  #|      const entry=manager.entries.get(id);if(!entry?.element||entry.disposed)return()=>{};
  #|      const token=Symbol('editor-input');
  #|      if(!entry.inputLocks.size){
  #|        finishComposition(entry);
  #|        entry.clearFileDrop?.();
  #|        entry.inputRestore={focused:document.activeElement===entry.element||!!manager.context.ownsFocus?.(entry.element),editable:entry.element.getAttribute('contenteditable')};
  #|      }
  #|      entry.inputLocks.add(token);entry.element.dataset.inputSuspended='';entry.element.contentEditable='false';
  #|      entry.syntax.focusBracket('', 0);
  #|      if(manager.attached===entry){detachContext(entry);manager.attached=null;}
  #|      if(manager.active===entry){manager.active=null;clearHighlights();}
  #|      if(document.activeElement===entry.element)entry.element.blur();
  #|      const caret=entry.element.parentElement.querySelector('[data-blocks-caret]');if(caret)caret.hidden=true;
  #|      send(entry,'blur');
  #|      const blockInput=event=>{if(!entry.inputLocks.size||event.key==='Escape')return;const target=event.target;if(target===document.body||target===document.documentElement||entry.element.contains(target)){event.preventDefault();event.stopImmediatePropagation();}};
  #|      if(entry.inputLocks.size===1){entry.inputBlocker=blockInput;for(const type of ['keydown','beforeinput','paste','cut'])document.addEventListener(type,blockInput,true);}
  #|      let released=false;return()=>{
  #|        if(released)return;released=true;entry.inputLocks.delete(token);if(entry.inputLocks.size)return;
  #|        for(const type of ['keydown','beforeinput','paste','cut'])document.removeEventListener(type,entry.inputBlocker,true);entry.inputBlocker=null;
  #|        const restore=entry.inputRestore;entry.inputRestore=null;if(entry.disposed||!entry.element.isConnected)return;
  #|        delete entry.element.dataset.inputSuspended;
  #|        entry.element.contentEditable=entry.state.readOnly?'false':restore?.editable||'false';
  #|        const target=document.activeElement;
  #|        if(restore?.focused&&document.hasFocus()&&(target===document.body||target===entry.element||entry.element.contains(target)))manager.focus(id);
  #|        else schedule(entry);
  #|      };
  #|    };
  #|    manager.dispose = entry => {
  #|      if (entry.disposed) return;
  #|      finishComposition(entry);
  #|      if (manager.active === entry) {
  #|        if (entry.element) detachContext(entry);
  #|        manager.active = null;
  #|        clearHighlight(selectionName);
  #|        clearHighlight(imeName);
  #|      }
  #|      if (manager.attached === entry) {
  #|        if (entry.element) detachContext(entry);
  #|        manager.attached = null;
  #|      }
  #|      entry.disposed = true;
  #|      for(const type of ['keydown','beforeinput','paste','cut'])document.removeEventListener(type,entry.inputBlocker,true);entry.inputLocks.clear();
  #|      entry.syntax.dispose();
  #|      entry.callback = () => {};
  #|      entry.clipboard = () => '{"accepted":false}';
  #|      clearPeers(entry);
  #|      if (entry.annotationStyle) {
  #|        clearHighlight('ourdocs-annotation-' + entry.id);
  #|        clearHighlight('ourdocs-annotation-active-line-' + entry.id);
  #|        clearHighlight('ourdocs-annotation-markers-' + entry.id);
  #|        entry.annotationStyle.remove();
  #|      }
  #|      entry.annotationLines?.remove();
  #|      entry.peerLayer?.remove();
  #|      entry.peerStyle?.remove();
  #|      entry.cleanup?.();
  #|      cancelAnimationFrame(entry.attach);
  #|      cancelAnimationFrame(entry.frame);
  #|      manager.entries.delete(entry.id);
  #|    };
  #|    document[key] = manager;
  #|  }
  #|  return document[key].register(id, initial, callback, clipboard, pasteImages, dropFiles, beginTextMove, syntax, mermaid, makeDropIndicator);
  #|}

///|
extern "js" fn sync_bridge(id : String, raw : String) -> Unit =
  #|(id, raw) => document[Symbol.for('ourdocs.blocks.input.v1')]?.sync(id, raw)

///|
extern "js" fn finish_bridge(id : String) -> Unit =
  #|(id) => document[Symbol.for('ourdocs.blocks.input.v1')]?.finish(id)

///|
extern "js" fn focus_bridge(id : String) -> Unit =
  #|(id) => document[Symbol.for('ourdocs.blocks.input.v1')]?.focus(id)

///|
/// Reveal the active endpoint once the editor has rendered the local change.
#alias(reveal_paste_caret)
pub extern "js" fn reveal_caret(id : String) -> Unit =
  #|(id) => document[Symbol.for('ourdocs.blocks.input.v1')]?.revealCaret(id)

///|
extern "js" fn dispose(bridge : Bridge) -> Unit =
  #|(bridge) => document[Symbol.for('ourdocs.blocks.input.v1')]?.dispose(bridge)

///|
pub extern "js" fn supported() -> Bool =
  #|() => typeof Highlight === 'function' && !!globalThis.CSS?.highlights

///|
extern "js" fn next_editor_id() -> String =
  #|() => { const k = Symbol.for('ourdocs.blocks.id'); document[k] = (document[k] || 0) + 1; return `blocks-editor-${document[k]}`; }

///|
extern "js" fn suspend_peer_bridge(id : String) -> Unit =
  #|(id) => document[Symbol.for('ourdocs.blocks.input.v1')]?.suspendPeers(id)
