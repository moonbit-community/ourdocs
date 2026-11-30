///|
#external
priv type InputContext

///|
extern "js" fn input_context() -> InputContext =
  #|() => {
  #|  const key = Symbol.for('ourdocs.blocks.context.v1');
  #|  if (document[key]) return document[key];
  #|  if (typeof EditContext === 'function') return document[key] = new EditContext();
  #|  // A scoped EditContext adapter, not a global implementation of the Web API.
  #|  // The browser owns one textarea's IME buffer; the editor owns its document.
  #|  class TextareaContext extends EventTarget {
  #|    constructor() {
  #|      super();
  #|      this.text = '';
  #|      this.selectionStart = this.selectionEnd = 0;
  #|      this.host = null;
  #|      this.composition = null;
  #|      this.ending = null;
  #|      this.input = document.createElement('textarea');
  #|      const input = this.input;
  #|      input.dataset.blocksInput = '';
  #|      input.tabIndex = -1;
  #|      input.wrap = 'off';
  #|      input.setAttribute('aria-label', 'Editor input');
  #|      input.setAttribute('autocapitalize', 'off');
  #|      input.setAttribute('autocomplete', 'off');
  #|      input.spellcheck = false;
  #|      input.style.cssText = 'position:fixed;left:0;top:0;width:1px;height:20px;opacity:0;pointer-events:none;resize:none;border:0;padding:0;margin:0;font-size:16px;white-space:pre;overflow-wrap:normal;word-break:normal;box-sizing:content-box;overflow:hidden;';
  #|      input.addEventListener('compositionstart', () => {
  #|        this.clearEnding();
  #|        this.composition = { base: this.text, start: this.selectionStart, end: this.selectionEnd };
  #|        this.emit('compositionstart');
  #|      });
  #|      input.addEventListener('input', event => {
  #|        // Read the actual buffer. Event.data is a preedit, not an append.
  #|        const ending = this.ending;
  #|        if (ending && (event.inputType === 'insertFromComposition' || event.inputType === 'insertCompositionText' || (event.inputType === 'insertText' || event.inputType === '') && event.data === ending.data)) {
  #|          // The commit was already published. Its callback may have drained
  #|          // remote updates, so never restore the old pre-delivery snapshot.
  #|          this.clearEnding();
  #|          this.syncInput();
  #|          return;
  #|        }
  #|        this.readInput();
  #|        if (this.composition) this.paintComposition();
  #|      });
  #|      input.addEventListener('compositionend', event => this.endComposition(event.data));
  #|      input.addEventListener('keydown', event => {
  #|        if (!event.isComposing && event.keyCode !== 229) this.clearEnding();
  #|      });
  #|      input.addEventListener('beforeinput', event => {
  #|        if (event.inputType === 'historyUndo' || event.inputType === 'historyRedo') {
  #|          event.preventDefault();
  #|          if (!this.composition) this.emit('command', { command: event.inputType === 'historyUndo' ? 'undo' : 'redo' });
  #|        }
  #|      });
  #|    }
  #|    emit(type, values = {}) {
  #|      this.dispatchEvent(Object.assign(new Event(type), values));
  #|    }
  #|    clearEnding() {
  #|      clearTimeout(this.endingTimer);
  #|      this.ending = null;
  #|    }
  #|    readInput() {
  #|      this.publish(this.input.value, this.input.selectionStart, this.input.selectionEnd);
  #|    }
  #|    publish(value, selectionStart, selectionEnd) {
  #|      const previous = this.text;
  #|      // Equal adjacent characters must not move an insertion to the end of
  #|      // that run: CRDT positions and inline marks depend on the real caret.
  #|      let start = 0;
  #|      const prefixLimit = Math.min(this.selectionStart, selectionStart);
  #|      while (start < prefixLimit && previous[start] === value[start]) start++;
  #|      let end = previous.length, newEnd = value.length;
  #|      const oldFloor = Math.max(start, this.selectionEnd);
  #|      const newFloor = Math.max(start, selectionEnd);
  #|      while (end > oldFloor && newEnd > newFloor && previous[end - 1] === value[newEnd - 1]) { end--; newEnd--; }
  #|      const insidePair = (text, offset) => offset > 0 && offset < text.length && text.charCodeAt(offset - 1) >= 0xd800 && text.charCodeAt(offset - 1) <= 0xdbff && text.charCodeAt(offset) >= 0xdc00 && text.charCodeAt(offset) <= 0xdfff;
  #|      if (insidePair(previous, start) || insidePair(value, start)) start--;
  #|      if (insidePair(previous, end) || insidePair(value, newEnd)) { end++; newEnd++; }
  #|      const changed = previous !== value || selectionStart !== this.selectionStart || selectionEnd !== this.selectionEnd;
  #|      this.text = value;
  #|      this.selectionStart = selectionStart;
  #|      this.selectionEnd = selectionEnd;
  #|      if (changed) this.emit('textupdate', { updateRangeStart: start, updateRangeEnd: end, text: value.slice(start, newEnd), selectionStart, selectionEnd });
  #|    }
  #|    paintComposition() {
  #|      const composition = this.composition;
  #|      const end = this.text.length - (composition.base.length - composition.end);
  #|      this.emit('textformatupdate', { getTextFormats: () => [{ rangeStart: composition.start, rangeEnd: Math.max(composition.start, end) }] });
  #|    }
  #|    endComposition(data) {
  #|      const composition = this.composition;
  #|      if (!composition) return;
  #|      // Do not rewrite value/selection during synchronous model callbacks:
  #|      // doing so resets WebKit's native composition range.
  #|      const prefix = composition.base.slice(0, composition.start);
  #|      const suffix = composition.base.slice(composition.end);
  #|      const value = data === '' ? composition.base : prefix + data + suffix;
  #|      const caret = data === '' ? composition.start : prefix.length + data.length;
  #|      this.publish(value, caret, caret);
  #|      this.composition = null;
  #|      // Engines may send the final input after compositionend. A fresh keydown
  #|      // clears this same-gesture guard so repeated characters remain possible.
  #|      this.ending = { data };
  #|      this.emit('compositionend');
  #|      this.endingTimer = setTimeout(() => {
  #|        this.ending = null;
  #|        this.syncInput();
  #|      }, 0);
  #|    }
  #|    finishComposition() {
  #|      if (!this.composition) return;
  #|      const composition = this.composition;
  #|      const end = this.input.value.length - (composition.base.length - composition.end);
  #|      this.endComposition(this.input.value.slice(composition.start, Math.max(composition.start, end)));
  #|    }
  #|    syncInput() {
  #|      if (this.composition || this.ending) return;
  #|      if (this.input.value !== this.text) this.input.value = this.text;
  #|      if (this.input.selectionStart !== this.selectionStart || this.input.selectionEnd !== this.selectionEnd) this.input.setSelectionRange(this.selectionStart, this.selectionEnd);
  #|    }
  #|    updateText(start, end, value) {
  #|      this.text = this.text.slice(0, start) + value + this.text.slice(end);
  #|      this.syncInput();
  #|    }
  #|    updateSelection(start, end) {
  #|      this.selectionStart = start;
  #|      this.selectionEnd = end;
  #|      this.syncInput();
  #|    }
  #|    attach(host) {
  #|      if (this.host === host) return;
  #|      this.host = host;
  #|      const root = host.shadowRoot || host.attachShadow({ mode: 'open' });
  #|      if (!root.querySelector('slot')) root.append(document.createElement('slot'));
  #|      root.append(this.input);
  #|      this.input.setAttribute('aria-label', host.getAttribute('aria-label') || 'Editor input');
  #|      queueMicrotask(() => { if (this.host === host) this.focus(); });
  #|    }
  #|    detach(host) {
  #|      if (this.host !== host) return;
  #|      this.finishComposition();
  #|      this.clearEnding();
  #|      this.host = null;
  #|      this.input.remove();
  #|    }
  #|    focus() {
  #|      if (!this.host || this.input.getRootNode().activeElement === this.input) return;
  #|      this.syncInput();
  #|      this.input.focus({ preventScroll: true });
  #|    }
  #|    ownsFocus(host) {
  #|      return this.host === host && host.shadowRoot?.activeElement === this.input;
  #|    }
  #|    updateControlBounds() {}
  #|    updateSelectionBounds() {}
  #|    updateCaretBounds(rect, typography, offset) {
  #|      const input = this.input;
  #|      // A transformed editor surface makes fixed coordinates local to it.
  #|      // Measure the origin again after scrolling instead of caching it.
  #|      const box = input.getBoundingClientRect();
  #|      const originLeft = box.left - parseFloat(input.style.left);
  #|      const originTop = box.top - parseFloat(input.style.top);
  #|      // The OS queries the textarea's native caret, not its outer rectangle.
  #|      // Match the rendered glyph metrics and expose exactly one native line.
  #|      // A fixed 16px font in a taller heading puts candidate UI above the
  #|      // visible baseline; soft wrapping a 1px input makes that worse.
  #|      const height = Math.max(1, rect.height);
  #|      input.style.fontFamily = typography.fontFamily;
  #|      input.style.fontSize = typography.fontSize;
  #|      input.style.fontWeight = typography.fontWeight;
  #|      input.style.fontStyle = typography.fontStyle;
  #|      input.style.letterSpacing = typography.letterSpacing;
  #|      input.style.lineHeight = height + 'px';
  #|      input.style.height = height + 'px';
  #|      input.style.left = Math.max(0, Math.min(innerWidth - 1, rect.left)) - originLeft + 'px';
  #|      // Keep the real caret coordinates near viewport edges; the OS decides
  #|      // whether to place candidates above or below, rather than lifting it.
  #|      input.style.top = rect.top - originTop + 'px';
  #|      const line = input.value.slice(0, offset).split(String.fromCharCode(10)).length - 1;
  #|      input.scrollTop = line * height;
  #|    }
  #|    updateCharacterBounds() {}
  #|  }
  #|  return document[key] = new TextareaContext();
  #|}

///|
/// Native EditContext still needs an editable host for the platform input type.
extern "js" fn native_input_context() -> Bool =
  #|()=>typeof EditContext==='function'
