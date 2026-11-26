///|
priv suberror DocumentToolsBinding {
  DocumentToolsBinding(String, @rabbita.Emit[(Bool, String)])
}

///|
fn load_document_tools_binding(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  guard payload is DocumentToolsBinding(id, emit) else { return None }
  let mut tagger = emit
  let stop = observe_document_tools(id, (docked, focused) => {
    scheduler.add(tagger((docked, focused)))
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
fn document_tools_dock(id : String) -> @rabbita.Val[Bool] {
  let (docked, _) = @rabbita.create_state_with_init(
    init=_ => (false, @rabbita.none),
    update=(_, change : (Bool, String), _) => {
      let (docked, focused) = change
      (
        docked,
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
  docked
}

///|
extern "js" fn observe_document_tools(
  id : String,
  changed : (Bool, String) -> Unit,
) -> () -> Unit =
  #|(id, changed) => {
  #|  let observer, docked = false;
  #|  const mounting = new MutationObserver(mount);
  #|  function mount() {
  #|    const slot = document.getElementById(id);
  #|    const root = slot?.closest('[data-editor-scrollport]');
  #|    if (!root) return;
  #|    mounting.disconnect();
  #|    observer = new IntersectionObserver(entries => {
  #|      const entry = entries.at(-1);
  #|      if (!slot.isConnected || !entry?.rootBounds) return;
  #|      const next = !entry.isIntersecting && entry.boundingClientRect.bottom <= entry.rootBounds.top;
  #|      if (next === docked) return;
  #|      docked = next;
  #|      const active = document.activeElement;
  #|      const focused = active?.closest('[data-document-toolbar]')?.dataset.documentToolbar === id
  #|        ? active.id || active.closest('.document-actions')?.querySelector('[data-document-menu-trigger]')?.id
  #|        : '';
  #|      changed(docked, focused || '');
  #|    }, { root });
  #|    observer.observe(slot);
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
