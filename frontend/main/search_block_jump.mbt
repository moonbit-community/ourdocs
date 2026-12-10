///|
extern "js" fn decode_block_fragment(block : String) -> String =
  #|block => { try { return decodeURIComponent(block); } catch { return ''; } }

///|
extern "js" fn reveal_search_block(editor : String, block : String) -> Unit =
  #|(editor, block) => {
  #|  const surface = document.getElementById(editor);
  #|  if (!surface) return;
  #|  const animationKey = Symbol.for('ourdocs.search.blockHighlight');
  #|  surface[animationKey]?.cancel();
  #|  delete surface[animationKey];
  #|  if (!block) return;
  #|  const target = Array.from(surface.querySelectorAll('[data-block-id]'))
  #|    .find(element => element.dataset.blockId === block && element.getClientRects().length);
  #|  if (!target) return;
  #|  target.scrollIntoView({ block: 'center', inline: 'nearest', behavior: 'instant' });
  #|  if (!target.hasAttribute('tabindex')) target.tabIndex = -1;
  #|  target.focus({ preventScroll: true });
  #|  const tint = { backgroundColor: 'var(--selected)' };
  #|  const reducedMotion = matchMedia('(prefers-reduced-motion: reduce)').matches;
  #|  const frames = reducedMotion ? [tint, tint] : [
  #|    { ...tint, offset: 0 },
  #|    { ...tint, offset: 1000 / 1300, easing: 'ease-out' },
  #|    { backgroundColor: getComputedStyle(target).backgroundColor, offset: 1 },
  #|  ];
  #|  const highlight = target.animate(frames, {
  #|    id: 'search-block-highlight', duration: reducedMotion ? 1000 : 1300,
  #|  });
  #|  surface[animationKey] = highlight;
  #|  highlight.onfinish = () => {
  #|    if (surface[animationKey] === highlight) delete surface[animationKey];
  #|  };
  #|}

///|
fn search_block_jump(
  editor : @browser.Editor,
  target : @rabbita.Val[(String, Int32)],
) -> @rabbita.Val[Unit] {
  target.switch_by(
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
              _ => reveal_search_block(editor.id, block),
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
