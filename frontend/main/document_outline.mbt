///|
#derive(Eq)
priv struct OutlineHeading {
  id : String
  level : Int32
  label : String
  children : Array[OutlineHeading]
}

///|
fn outline_headings(document : @core.Document) -> Array[OutlineHeading] {
  let headings = []
  let parents : Array[OutlineHeading] = []
  for leaf in document.leaves() {
    guard leaf.kind is Heading(level) else { continue }
    let label = leaf.text.replace_all(old="\u2028", new=" ").trim().to_owned()
    while parents.last() is Some(parent) && parent.level >= level {
      parents.pop() |> ignore
    }
    // An unnamed heading still ends the preceding section at this level.
    guard !label.is_empty() else { continue }
    let heading = { id: leaf.id, level, label, children: [], }
    if parents.last() is Some(parent) {
      parent.children.push(heading)
    } else {
      headings.push(heading)
    }
    parents.push(heading)
  }
  headings
}

///|
fn unfold_block_ancestors(
  editor : @browser.Editor,
  folded : Set[String],
  block : String,
) -> Array[@cmd.Cmd] {
  let document = (editor.read)().document
  folded
  .iter()
  .filter_map(parent => {
    let section = document.heading_section(parent)
    guard section.length() > 1 else { return None }
    let content : @core.Document = { blocks: section[1:].to_owned(), }
    if content.block(block) is Some(_) {
      Some((editor.set_heading_fold)((parent, false)))
    } else {
      None
    }
  })
  .to_array()
}

///|
fn jump_to_heading(
  editor : @browser.Editor,
  folded : Set[String],
  outline : String,
  heading : String,
) -> @cmd.Cmd {
  let commands = unfold_block_ancestors(editor, folded, heading)
  commands.push(
    @cmd.custom_cmd(
      _ => reveal_outline_heading(editor.id, outline, heading),
      kind=@cmd.after_render,
    ),
  )
  @rabbita.batch(commands)
}

///|
priv suberror OutlineScrollBinding {
  OutlineScrollBinding(String, String, @rabbita.Emit[String])
}

///|
fn load_outline_scroll_binding(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  guard payload is OutlineScrollBinding(editor, nav, emit) else { return None }
  let mut tagger = emit
  let stop = watch_outline_scroll(editor, nav, id => scheduler.add(tagger(id)))
  Some({
    unload: _ => stop(),
    update_tagger: payload => {
      if payload is OutlineScrollBinding(_, _, next) {
        tagger = next
      }
    },
  })
}

///|
extern "js" fn watch_outline_scroll(
  editor : String,
  nav : String,
  changed : (String) -> Unit,
) -> () -> Unit =
  #|(editor, nav, changed) => {
  #|  const abort = new AbortController();
  #|  const headingsSelector = ':is(h1,h2,h3,h4)[data-block-id]';
  #|  let frame = 0, last, navigation, dialog, viewport, surface, jump, headings = [], dirty = true;
  #|  const schedule = () => {
  #|    if (!frame) frame = requestAnimationFrame(() => { frame = 0; measure(); });
  #|  };
  #|  const size = new ResizeObserver(schedule);
  #|  const content = new MutationObserver(() => { dirty = true; schedule(); });
  #|  const mounts = new MutationObserver(schedule);
  #|  const report = id => {
  #|    if (id === last) return;
  #|    last = id;
  #|    changed(id);
  #|  };
  #|  function measure() {
  #|    if (!navigation) {
  #|      navigation = document.getElementById(nav);
  #|      dialog = navigation?.closest('dialog');
  #|      surface = document.getElementById(editor);
  #|      viewport = surface?.closest('[data-editor-scrollport]');
  #|      if (!dialog || !viewport) { navigation = null; return; }
  #|      mounts.disconnect();
  #|      viewport.addEventListener('scroll', schedule, { signal: abort.signal, passive: true });
  #|      size.observe(viewport);
  #|      size.observe(surface.closest('.document-paper') ?? surface);
  #|      const attributes = { attributes: true, attributeFilter: ['hidden', 'data-block-id'] };
  #|      content.observe(dialog, { attributes: true, attributeFilter: ['open'] });
  #|      content.observe(surface, { childList: true, subtree: true, ...attributes });
  #|      content.observe(navigation, { childList: true, subtree: true });
  #|    }
  #|    if (!navigation.isConnected || !dialog.open) {
  #|      jump = null;
  #|      return;
  #|    }
  #|    if (dirty) {
  #|      dirty = false;
  #|      const listed = new Set([...navigation.querySelectorAll('[data-outline-heading]')]
  #|        .map(item => item.dataset.outlineHeading));
  #|      headings = [...surface.querySelectorAll(headingsSelector)]
  #|        .filter(heading => listed.has(heading.dataset.blockId) && !heading.closest('[hidden]'));
  #|    }
  #|    const scrollTop = viewport.scrollTop;
  #|    const viewportTop = viewport.getBoundingClientRect().top;
  #|    const target = jump && Math.abs(scrollTop - jump.scrollTop) < 1
  #|      ? headings.find(heading => heading.dataset.blockId === jump.id)
  #|      : null;
  #|    // Keep an explicit jump selected at a clamped position until scrolling or reflow moves it.
  #|    if (target && Math.abs(target.getBoundingClientRect().top - viewportTop - jump.offset) < 1) {
  #|      report(jump.id);
  #|      return;
  #|    }
  #|    jump = null;
  #|    const end = viewport.scrollHeight - viewport.clientHeight;
  #|    const line = viewportTop + Math.min(120, viewport.clientHeight * 0.2);
  #|    // The last heading may never reach the reading line when its section is short.
  #|    const current = end > 1 && scrollTop >= end - 1
  #|      ? headings.at(-1)
  #|      : headings.findLast(heading => heading.getBoundingClientRect().top <= line) ?? headings[0];
  #|    report(current?.dataset.blockId ?? '');
  #|  }
  #|  document.addEventListener('ourdocs-outline-jump', event => {
  #|    if (event.target?.id !== nav) return;
  #|    jump = event.detail;
  #|    report(jump.id);
  #|  }, { signal: abort.signal });
  #|  mounts.observe(document.getElementById('app'), { childList: true, subtree: true });
  #|  schedule();
  #|  return () => {
  #|    abort.abort();
  #|    cancelAnimationFrame(frame);
  #|    mounts.disconnect();
  #|    size.disconnect();
  #|    content.disconnect();
  #|  };
  #|}

///|
extern "js" fn reveal_outline_heading(
  editor : String,
  outline : String,
  block : String,
) -> Unit =
  #|(editor, outline, block) => {
  #|  const surface = document.getElementById(editor);
  #|  const navigation = document.getElementById(outline);
  #|  const viewport = surface?.closest('[data-editor-scrollport]');
  #|  const id = CSS.escape(block);
  #|  const heading = surface?.querySelector(':is(h1,h2,h3,h4)[data-block-id="' + id + '"]');
  #|  if (!viewport || !navigation || !heading || heading.closest('[hidden]')) return;
  #|  const margin = parseFloat(getComputedStyle(heading).scrollMarginBlockStart) || 0;
  #|  const viewportTop = viewport.getBoundingClientRect().top;
  #|  const top = viewport.scrollTop + heading.getBoundingClientRect().top - viewportTop - margin;
  #|  viewport.scrollTo({ top, behavior: 'instant' });
  #|  const detail = {
  #|    id: block,
  #|    scrollTop: viewport.scrollTop,
  #|    offset: heading.getBoundingClientRect().top - viewportTop,
  #|  };
  #|  navigation.dispatchEvent(new CustomEvent('ourdocs-outline-jump', { bubbles: true, detail }));
  #|  if (navigation.closest('dialog')?.matches(':modal')) {
  #|    navigation.querySelector('[data-outline-heading="' + id + '"]')?.focus({ preventScroll: true });
  #|  } else {
  #|    heading.tabIndex = -1;
  #|    heading.focus({ preventScroll: true });
  #|  }
  #|  const jumpHighlight = Symbol.for('ourdocs.outline.jumpHighlight');
  #|  surface[jumpHighlight]?.cancel();
  #|  const tint = 'var(--selected)';
  #|  const reducedMotion = matchMedia('(prefers-reduced-motion: reduce)').matches;
  #|  const frames = reducedMotion
  #|    ? [{ backgroundColor: tint }, { backgroundColor: tint }]
  #|    : [
  #|        { backgroundColor: tint, offset: 0 },
  #|        { backgroundColor: tint, offset: 0.35, easing: 'ease-out' },
  #|        { backgroundColor: 'transparent', offset: 1 },
  #|      ];
  #|  const highlight = heading.animate(frames, { id: 'outline-jump-highlight', duration: 800 });
  #|  surface[jumpHighlight] = highlight;
  #|  highlight.onfinish = () => {
  #|    if (surface[jumpHighlight] === highlight) delete surface[jumpHighlight];
  #|  };
  #|}

///|
extern "js" fn reveal_current_outline_item(outline : String) -> Unit =
  #|outline => {
  #|  const navigation = document.getElementById(outline);
  #|  const item = navigation?.querySelector('[aria-current="location"]');
  #|  if (!item || !navigation.clientHeight) return;
  #|  const itemBox = item.getBoundingClientRect(), frame = navigation.getBoundingClientRect();
  #|  if (itemBox.top < frame.top) navigation.scrollTop += itemBox.top - frame.top;
  #|  else if (itemBox.bottom > frame.bottom) navigation.scrollTop += itemBox.bottom - frame.bottom;
  #|}

///|
fn outline_list(
  headings : Array[OutlineHeading],
  active : String,
  jump : (String) -> @cmd.Cmd,
) -> @html.Html {
  let items : Map[String, @html.Html] = Map([])
  for heading in headings {
    items[heading.id] = @html.li([
      button(
        class="document-outline-item",
        type_="button",
        attrs=Attrs::build()
          .data_set("outline-heading", heading.id)
          .aria_current(if active == heading.id { "location" } else { "false" })
          .on_click(_ => jump(heading.id)),
        heading.label,
      ),
      if heading.children.is_empty() {
        nothing
      } else {
        outline_list(heading.children, active, jump)
      },
    ])
  }
  @html.ol(class="document-outline-list", items)
}

///|
fn document_outline_component(
  editor : @browser.Editor,
  language : @rabbita.Val[String],
  selected : @rabbita.Val[Bool],
) -> @rabbita.Val[@html.Html] {
  // Keep the selected tab mounted while the desktop dialog slides closed.
  selected.switch_by(
    selected => {
      if selected {
        document_outline_view(editor, language)
      } else {
        @rabbita.Val::constant(nothing)
      }
    },
    by=selected => selected.to_string(),
  )
}

///|
fn document_outline_view(
  editor : @browser.Editor,
  language : @rabbita.Val[String],
) -> @rabbita.Val[@html.Html] {
  let nav_id = editor.id + "-outline-nav"
  let (active, _) = @rabbita.create_state_with_init(
    init=_ => ("", @rabbita.none),
    update=(_, next : String, _) => {
      (
        next,
        @cmd.custom_cmd(
          _ => reveal_current_outline_item(nav_id),
          kind=@cmd.after_render,
        ),
      )
    },
    subscriptions=(_, emit) => {
      @sub.custom_sub(
        "outline-scroll:" + editor.id,
        Local,
        OutlineScrollBinding(editor.id, nav_id, emit),
        @sub.SubLoader(load_outline_scroll_binding),
      )
    },
  )
  let headings = editor.state
    .map(view => view.snapshot.document)
    .map(outline_headings)
  headings.view4(editor.folded_headings, language, active, (
    headings,
    folded,
    language,
    active,
  ) => {
    let label = @i18n.text(language, "outline.title")
    nav(
      id=nav_id,
      class="document-outline-body",
      attrs=Attrs::build().aria_label(label),
      if headings.is_empty() {
        p(class="document-outline-empty", @i18n.text(language, "outline.empty"))
      } else {
        outline_list(headings, active, heading => {
          jump_to_heading(editor, folded, nav_id, heading)
        })
      },
    )
  })
}
