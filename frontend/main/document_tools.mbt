///|
priv suberror DocumentToolsBinding {
  DocumentToolsBinding(String, @rabbita.Emit[(Bool, Bool, String)])
}

///|
fn load_document_tools_binding(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  guard payload is DocumentToolsBinding(id, emit) else { return None }
  let mut tagger = emit
  let stop = observe_document_tools(id, (docked, title_visible, focused) => {
    scheduler.add(tagger((docked, title_visible, focused)))
  })
  Some({
    unload: _ => stop(),
    update_tagger: payload => {
      if payload is DocumentToolsBinding(_, next) {
        tagger = next
      }
    },
  })
}

///|
fn document_heading_visibility(id : String) -> @rabbita.Val[(Bool, Bool)] {
  let (visibility, _) = @rabbita.create_state_with_init(
    init=_ => ((false, true), @rabbita.none),
    update=(_, change : (Bool, Bool, String), _) => {
      let (docked, title_visible, focused) = change
      (
        (docked, title_visible),
        if focused.is_empty() {
          @rabbita.none
        } else {
          @cmd.custom_cmd(
            _ => focus_document_tool(id, focused),
            kind=@cmd.after_render,
          )
        },
      )
    },
    subscriptions=(_, emit) => {
      @sub.custom_sub(
        "document-tools:" + id,
        Local,
        DocumentToolsBinding(id, emit),
        @sub.SubLoader(load_document_tools_binding),
      )
    },
  )
  visibility
}

///|
extern "js" fn observe_document_tools(
  id : String,
  changed : (Bool, Bool, String) -> Unit,
) -> () -> Unit =
  #|(id, changed) => {
  #|  let observer, docked = false, titleVisible = true;
  #|  const mounting = new MutationObserver(mount);
  #|  function mount() {
  #|    const slot = document.getElementById(id);
  #|    const title = slot?.closest('.document-heading')?.querySelector('.document-page-title');
  #|    const root = slot?.closest('[data-editor-scrollport]');
  #|    if (!root || !title) return;
  #|    mounting.disconnect();
  #|    observer = new IntersectionObserver(entries => {
  #|      if (!slot.isConnected) return;
  #|      const before = docked, beforeTitle = titleVisible;
  #|      for (const entry of entries) {
  #|        if (!entry.rootBounds) continue;
  #|        if (entry.target === slot) docked = !entry.isIntersecting && entry.boundingClientRect.bottom <= entry.rootBounds.top;
  #|        else titleVisible = entry.isIntersecting;
  #|      }
  #|      if (docked === before && titleVisible === beforeTitle) return;
  #|      const active = document.activeElement;
  #|      const focused = docked !== before && active?.closest('[data-document-toolbar]')?.dataset.documentToolbar === id
  #|        ? active.id || active.closest('.document-actions')?.querySelector('[data-document-menu-trigger]')?.id
  #|        : '';
  #|      if (titleVisible && !beforeTitle && active?.matches('[data-breadcrumb-title]')) {
  #|        const control = title.querySelector('button, textarea');
  #|        (control || title).focus({ preventScroll: true });
  #|      }
  #|      changed(docked, titleVisible, focused || '');
  #|    }, { root });
  #|    observer.observe(slot);
  #|    observer.observe(title);
  #|  }
  #|  mounting.observe(document.getElementById('app'), { childList: true, subtree: true });
  #|  mount();
  #|  return () => {
  #|    mounting.disconnect();
  #|    observer?.disconnect();
  #|  };
  #|}

///|
extern "js" fn focus_document_tool(id : String, button : String) -> Unit =
  #|(id, button) => {
  #|  const control = document.getElementById(button);
  #|  if (control?.closest('[data-document-toolbar]')?.dataset.documentToolbar === id) {
  #|    control.focus({ preventScroll: true });
  #|  }
  #|}
