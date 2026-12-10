///|
extern "js" fn decode_block_fragment(block : String) -> String =
  #|block => { try { return decodeURIComponent(block); } catch { return ''; } }

///|
extern "js" fn reveal_search_block(
  editor : String,
  block : String,
  snippet_json : String,
) -> Unit =
  #|(editor, block, snippetJson) => {
  #|  const surface = document.getElementById(editor);
  #|  if (!surface) return;
  #|  const cleanupKey = Symbol.for('ourdocs.search.matchHighlight');
  #|  surface[cleanupKey]?.();
  #|  surface.querySelector('[data-search-anchor]')?.removeAttribute('data-search-anchor');
  #|  if (!block) return;
  #|  const target = Array.from(surface.querySelectorAll(`[data-block-id="${CSS.escape(block)}"]`))
  #|    .find(element => element.dataset.blockId === block && element.getClientRects().length);
  #|  if (!target) return;
  #|  target.scrollIntoView({ block: 'center', inline: 'nearest', behavior: 'instant' });
  #|  target.setAttribute('data-search-anchor', '');
  #|  if (!target.hasAttribute('tabindex')) target.tabIndex = -1;
  #|  target.focus({ preventScroll: true });
  #|  if (!CSS.highlights || typeof Highlight !== 'function') return;
  #|
  #|  const fragments = JSON.parse(snippetJson);
  #|  if (!fragments.some(fragment => fragment.matched)) return;
  #|  const walker = document.createTreeWalker(target, NodeFilter.SHOW_TEXT);
  #|  const parts = [];
  #|  let text = '';
  #|  for (let node = walker.nextNode(); node; node = walker.nextNode()) {
  #|    if (!node.length) continue;
  #|    parts.push({ node, start: text.length });
  #|    text += node.data;
  #|  }
  #|  // Match the index's substitutions without changing UTF-16 offsets.
  #|  text = text.replace(/[\u0000-\u0002\ufffc]/gu, ' ');
  #|  const excerpt = fragments.map(fragment => fragment.text).join('');
  #|  let offset = text.indexOf(excerpt);
  #|  if (offset === -1) {
  #|    if (fragments[0].matched || !fragments[0].text.startsWith('… ')) return;
  #|    const clipped = text.indexOf(excerpt.slice(2));
  #|    if (clipped === -1) return;
  #|    offset = clipped - 2;
  #|  }
  #|  const highlight = new Highlight();
  #|  let partIndex = 0;
  #|  for (const fragment of fragments) {
  #|    const start = offset;
  #|    offset += fragment.text.length;
  #|    if (!fragment.matched || start === offset) continue;
  #|    while (parts[partIndex + 1]?.start <= start) partIndex++;
  #|    const first = parts[partIndex];
  #|    while (parts[partIndex + 1]?.start < offset) partIndex++;
  #|    const last = parts[partIndex];
  #|    highlight.add(new StaticRange({
  #|      startContainer: first.node, startOffset: start - first.start,
  #|      endContainer: last.node, endOffset: offset - last.start,
  #|    }));
  #|  }
  #|  if (!highlight.size) return;
  #|  const name = 'ourdocs-search-match';
  #|  CSS.highlights.get(name)?.clear();
  #|  CSS.highlights.set(name, highlight);
  #|  const reducedMotion = matchMedia('(prefers-reduced-motion: reduce)').matches;
  #|  let frame = 0;
  #|  const cleanup = () => {
  #|    clearTimeout(hold);
  #|    cancelAnimationFrame(frame);
  #|    highlight.clear();
  #|    if (CSS.highlights.get(name) === highlight) CSS.highlights.delete(name);
  #|    target.style.removeProperty('--search-match-strength');
  #|    delete surface[cleanupKey];
  #|  };
  #|  const hold = setTimeout(() => {
  #|    if (reducedMotion || !target.isConnected || !highlight.size) return cleanup();
  #|    const start = performance.now();
  #|    const fade = now => {
  #|      const progress = Math.max(0, (now - start) / 300);
  #|      if (progress >= 1 || !target.isConnected || !highlight.size) return cleanup();
  #|      target.style.setProperty('--search-match-strength', `${100 * (1 - progress)}%`);
  #|      frame = requestAnimationFrame(fade);
  #|    };
  #|    frame = requestAnimationFrame(fade);
  #|  }, 1000);
  #|  surface[cleanupKey] = cleanup;
  #|}

///|
fn search_block_jump(
  editor : @browser.Editor,
  target : @rabbita.Val[(String, Int32, Array[SearchFragment])],
) -> @rabbita.Val[Unit] {
  target
  .map(target => {
    let (block, activation) = document_fragment(target, "block-")
    (block, activation, target.2)
  })
  .switch_by(
    target => {
      let block = decode_block_fragment(target.0)
      let (jump, _) = @rabbita.create_state_with_input(
        input=editor.folded_headings,
        init=(_ : @rabbita.Emit[Unit], folded) => {
          let commands = if block.is_empty() {
            []
          } else {
            unfold_block_ancestors(editor, folded, block)
          }
          commands.push(
            @cmd.custom_cmd(
              _ => {
                reveal_search_block(
                  editor.id,
                  block,
                  @json.to_json(target.2).stringify(),
                )
              },
              kind=@cmd.after_render,
            ),
          )
          ((), @rabbita.batch(commands))
        },
        update=(value, _, _, _) => (value, @rabbita.none),
      )
      jump
    },
    by=target => target.1.to_string() + ":" + target.0,
  )
}
