///|
#derive(Eq)
priv struct BreadcrumbData {
  path : String
  space : Space?
  document : Document?
  folders : Array[Folder]
  at_workspace : Bool
  language : String
}

///|
fn workspace_breadcrumb_data(
  space_id : String,
  data : LoadState[SpaceData],
  shared : LoadState[SharedDocuments],
  path : String,
  language : String,
) -> BreadcrumbData {
  let (space, documents, index) = match data {
    Ready(data) => (Some(data.space), data.documents, data.folder_index())
    _ => (None, [], empty_folder_index)
  }
  let shared_documents = match shared {
    Ready(shared) => shared.documents
    _ => []
  }
  let document = documents
    .iter()
    .concat(shared_documents.iter())
    .find_first(doc => Some(encoded(doc.id)) == document_id(path))
  let current_folder = match document {
    Some(document) => index.locations.get(document.id)
    None => workspace_folder_id(path, space_id)
  }
  {
    path,
    space,
    document,
    folders: index.trail(current_folder),
    at_workspace: path == "/" ||
    path == "/login" ||
    path == "/spaces/" + space_id,
    language,
  }
}

///|
#derive(Eq)
priv struct BreadcrumbState {
  path : String
  collapsed : Int32
  menu : @menu.State?
}

///|
priv enum BreadcrumbMsg {
  BreadcrumbLayout(String, Int32)
  ToggleBreadcrumbMenu
  BreadcrumbMenuEvent(@menu.Event)
}

///|
let breadcrumb_nav_id = "workspace-breadcrumbs"

///|
let breadcrumb_trigger_id = "workspace-breadcrumb-trigger"

///|
let breadcrumb_menu_id = "workspace-breadcrumb-menu"

///|
fn breadcrumb_menu_items(
  data : BreadcrumbData,
  count : Int32,
) -> Array[@menu.Item] {
  let root = data.space.map(space => encoded(space.id)).unwrap_or("")
  let ancestors = if data.document is Some(_) {
    data.folders.length()
  } else {
    (data.folders.length() - 1).max(0)
  }
  data.folders[:count.min(ancestors)].map(folder => {
    @menu.Item::new(
      workspace_folder_path(root, Some(folder.id)),
      folder.name,
      icon="folder",
    )
  })
}

///|
fn sync_breadcrumb_menu(restore~ : Bool = false) -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      @menu.sync(breadcrumb_menu_id)
      if restore {
        focus_breadcrumb_trigger(breadcrumb_nav_id, breadcrumb_trigger_id)
      }
    },
    kind=@cmd.after_render,
  )
}

///|
fn workspace_breadcrumbs_component(
  input : @rabbita.Val[BreadcrumbData],
) -> @rabbita.Val[@html.Html] {
  let (state, emit) = @rabbita.create_state_with_input(
    input~,
    init=(_, data) => {
      ({ path: data.path, collapsed: 0, menu: None, }, @rabbita.none)
    },
    update=(state, data, msg, _) => {
      let items = if state.path == data.path {
        breadcrumb_menu_items(data, state.collapsed)
      } else {
        []
      }
      match msg {
        BreadcrumbLayout(path, count) if path == data.path => {
          let menu = if path == state.path && count > 0 {
            state.menu.map(menu => {
              menu.reconcile(breadcrumb_menu_items(data, count))
            })
          } else {
            None
          }
          let restore = breadcrumb_layout_moves_focus(
            breadcrumb_nav_id, breadcrumb_trigger_id, breadcrumb_menu_id, count,
          )
          ({ path, collapsed: count, menu, }, sync_breadcrumb_menu(restore~))
        }
        ToggleBreadcrumbMenu if !items.is_empty() && state.menu is None =>
          (
            {
              ..state,
              menu: Some(@menu.update(items, @menu.State::new(), First).state),
            },
            sync_breadcrumb_menu(),
          )
        ToggleBreadcrumbMenu if state.menu is Some(_) =>
          ({ ..state, menu: None, }, sync_breadcrumb_menu(restore=true))
        BreadcrumbMenuEvent(Dismiss(restore)) if state.menu is Some(_) =>
          ({ ..state, menu: None, }, sync_breadcrumb_menu(restore~))
        BreadcrumbMenuEvent(Open(_, last)) if !items.is_empty() => {
          let event = if last { @menu.Last } else { @menu.First }
          let menu = @menu.update(items, @menu.State::new(), event).state
          ({ ..state, menu: Some(menu), }, sync_breadcrumb_menu())
        }
        BreadcrumbMenuEvent(event) if !items.is_empty() &&
          state.menu is Some(menu) => {
          let result = @menu.update(items, menu, event)
          match result.effect {
            Close(restore) =>
              ({ ..state, menu: None, }, sync_breadcrumb_menu(restore~))
            _ =>
              ({ ..state, menu: Some(result.state), }, sync_breadcrumb_menu())
          }
        }
        _ => (state, @rabbita.none)
      }
    },
    subscriptions=(_, _, emit) => {
      @sub.batch([
        @menu.subscription(
          breadcrumb_menu_id,
          "",
          emit.map(event => BreadcrumbMenuEvent(event)),
        ),
        @sub.custom_sub(
          "workspace-breadcrumb-layout",
          Local,
          BreadcrumbBinding(breadcrumb_nav_id, emit),
          @sub.SubLoader(load_breadcrumb_binding),
        ),
      ])
    },
  )
  state.view2(input, (state, data) => workspace_breadcrumbs(data, state, emit))
}

///|
fn workspace_breadcrumbs(
  data : BreadcrumbData,
  state : BreadcrumbState,
  emit : @rabbita.Emit[BreadcrumbMsg],
) -> @html.Html {
  let root = data.space.map(space => encoded(space.id)).unwrap_or("")
  let count = if state.path == data.path { state.collapsed } else { 0 }
  let menu_items = breadcrumb_menu_items(data, count)
  let opened = !menu_items.is_empty() && state.menu is Some(_)
  let root_attrs = Attrs::build().aria_current(
    if data.at_workspace {
      "page"
    } else {
      "false"
    },
  )
  let root_attrs = if root.is_empty() {
    root_attrs
  } else {
    root_attrs.data_set("folder-drop-target", "")
  }
  let items = [
    @html.li(
      class="breadcrumb-root",
      a(
        href=if root.is_empty() {
          "/"
        } else {
          workspace_folder_path(root, None)
        },
        attrs=root_attrs,
        [
          icon(if data.at_workspace { "folder" } else { "back" }),
          span(
            data.space
            .map(space => space.name)
            .unwrap_or(@i18n.text(data.language, "navigation.workspace")),
          ),
        ],
      ),
    ),
    @html.li(class="breadcrumb-overflow", hidden=menu_items.is_empty(), [
      icon("arrow"),
      button(
        id=breadcrumb_trigger_id,
        type_="button",
        class="icon-button breadcrumb-overflow-trigger",
        attrs=Attrs::build()
          .aria_label(@i18n.text(data.language, "navigation.showFolders"))
          .aria_controls(breadcrumb_menu_id)
          .aria_haspopup("menu")
          .aria_expanded(opened.to_string())
          .data_set("menu-trigger", breadcrumb_menu_id)
          .data_set("menu-open-on", "click")
          .data_set(
            "tooltip",
            @i18n.text(data.language, "navigation.showFolders"),
          ),
        on_click=emit(ToggleBreadcrumbMenu),
        icon("more"),
      ),
      if opened && state.menu is Some(menu) {
        @menu.view(
          breadcrumb_menu_id,
          menu_items,
          menu,
          emit.map(event => BreadcrumbMenuEvent(event)),
          class_="editor-floating breadcrumb-overflow-menu",
          // Keep tap targets stable when WebKit moves focus inside the menu.
          attrs=Attrs::build()
            .data_set("menu-anchor", "trigger")
            .data_set("menu-positioning", "fallback"),
          label=@i18n.text(data.language, "navigation.showFolders"),
          heading=nothing,
          href=item => Some(item.id),
          icon~,
        )
      } else {
        nothing
      },
    ]),
    ..data.folders.mapi((index, folder) => {
      let active = data.document is None && index + 1 == data.folders.length()
      @html.li(
        class=if active { "breadcrumb-current" } else { "breadcrumb-ancestor" },
        hidden=!active && index < count,
        [
          icon("arrow"),
          a(
            href=workspace_folder_path(root, Some(folder.id)),
            attrs=Attrs::build()
              .aria_current(if active { "page" } else { "false" })
              .data_set("folder-drop-target", folder.id)
              .data_set("tooltip", folder.name),
            span(folder.name),
          ),
        ],
      )
    }),
  ]
  if data.document is Some(document) {
    items.push(
      @html.li(
        class="breadcrumb-current",
        attrs=Attrs::build().data_set("breadcrumb-document", ""),
        [
          icon("arrow"),
          a(
            href="/documents/" + encoded(document.id),
            attrs=Attrs::build()
              .aria_current("page")
              .data_set("breadcrumb-title", "")
              .data_set("tooltip", document.title),
            span(document.title),
          ),
        ],
      ),
    )
  }
  let parent = if data.document is Some(_) {
    data.folders.last()
  } else {
    data.folders.get(data.folders.length() - 2)
  }
  let back_label = @i18n.text(data.language, "navigation.back")
  nav(
    id=breadcrumb_nav_id,
    class="breadcrumbs",
    attrs=Attrs::build()
      .aria_label(@i18n.text(data.language, "navigation.breadcrumbs"))
      .data_set("breadcrumb-path", data.path),
    [
      @html.ol(items),
      if data.at_workspace {
        nothing
      } else {
        a(
          class="icon-button breadcrumb-back",
          href=if root.is_empty() {
            "/"
          } else {
            workspace_folder_path(root, parent.map(folder => folder.id))
          },
          attrs=Attrs::build()
            .aria_label(back_label)
            .data_set("tooltip", back_label),
          icon("back"),
        )
      },
    ],
  )
}

///|
priv suberror BreadcrumbBinding {
  BreadcrumbBinding(String, @rabbita.Emit[BreadcrumbMsg])
}

///|
fn load_breadcrumb_binding(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  guard payload is BreadcrumbBinding(id, emit) else { return None }
  let mut tagger = emit
  let stop = observe_breadcrumb_layout(id, (path, count) => {
    scheduler.add(tagger(BreadcrumbLayout(path, count)))
  })
  Some({
    unload: _ => stop(),
    update_tagger: payload => {
      if payload is BreadcrumbBinding(_, next) {
        tagger = next
      }
    },
  })
}

///|
extern "js" fn observe_breadcrumb_layout(
  id : String,
  changed : (String, Int32) -> Unit,
) -> () -> Unit =
  #|(id, changed) => {
  #|  let list, frame = 0, disposed = false, lastPath, lastCount;
  #|  const schedule = () => {
  #|    if (disposed || frame) return;
  #|    frame = requestAnimationFrame(() => {
  #|      frame = 0;
  #|      measure();
  #|    });
  #|  };
  #|  const resize = new ResizeObserver(schedule);
  #|  const content = new MutationObserver(schedule);
  #|  function measure() {
  #|    const nav = document.getElementById(id);
  #|    if (!nav) return;
  #|    if (list !== nav.firstElementChild) {
  #|      list = nav.firstElementChild;
  #|      resize.disconnect();
  #|      resize.observe(list);
  #|      content.disconnect();
  #|      content.observe(nav, {
  #|        childList: true, subtree: true, characterData: true,
  #|        attributeFilter: ['data-breadcrumb-path'],
  #|      });
  #|      content.observe(nav.closest('.workspace-topbar'), { attributeFilter: ['data-show-document-breadcrumb'] });
  #|    }
  #|    const ancestors = [...list.querySelectorAll(':scope > .breadcrumb-ancestor')];
  #|    let count = 0;
  #|    if (ancestors.length && list.clientWidth) {
  #|      const style = getComputedStyle(list);
  #|      const gap = parseFloat(style.columnGap);
  #|      const available = list.clientWidth - parseFloat(style.paddingInlineStart) - parseFloat(style.paddingInlineEnd);
  #|      // Measure all labels without changing which links are in the tab order.
  #|      list.toggleAttribute('data-breadcrumb-measuring', true);
  #|      const width = item => item.getBoundingClientRect().width;
  #|      const root = list.querySelector(':scope > .breadcrumb-root');
  #|      const current = list.querySelector(':scope > .breadcrumb-current');
  #|      const showDocument = nav.closest('.workspace-topbar').dataset.showDocumentBreadcrumb === 'true';
  #|      const currentWidth = current && (showDocument || !current.hasAttribute('data-breadcrumb-document'))
  #|        ? gap + width(current) : 0;
  #|      const more = list.querySelector(':scope > .breadcrumb-overflow');
  #|      const widths = ancestors.map(item => width(item) + gap);
  #|      let required = width(root) + currentWidth +
  #|        widths.reduce((sum, value) => sum + value, 0);
  #|      if (required > available + 0.5) {
  #|        required += width(more) + gap;
  #|        while (required > available + 0.5 && count < widths.length) {
  #|          required -= widths[count++];
  #|        }
  #|      }
  #|      list.removeAttribute('data-breadcrumb-measuring');
  #|    }
  #|    const path = nav.dataset.breadcrumbPath;
  #|    if (path !== lastPath || count !== lastCount) {
  #|      lastPath = path;
  #|      lastCount = count;
  #|      changed(path, count);
  #|    }
  #|  }
  #|  const mounts = new MutationObserver(() => { if (!list?.isConnected) schedule(); });
  #|  mounts.observe(document.getElementById('app'), { childList: true, subtree: true });
  #|  document.fonts?.ready.then(schedule);
  #|  schedule();
  #|  return () => {
  #|    disposed = true;
  #|    cancelAnimationFrame(frame);
  #|    resize.disconnect();
  #|    content.disconnect();
  #|    mounts.disconnect();
  #|  };
  #|}

///|
extern "js" fn breadcrumb_layout_moves_focus(
  nav : String,
  trigger : String,
  menu : String,
  count : Int32,
) -> Bool =
  #|(nav, trigger, menu, count) => {
  #|  const active = document.activeElement;
  #|  if (count === 0) return active?.id === trigger || !!document.getElementById(menu)?.contains(active);
  #|  const list = document.getElementById(nav)?.firstElementChild;
  #|  const row = active?.closest('.breadcrumb-ancestor');
  #|  if (!row || row.parentElement !== list) return false;
  #|  const ancestors = Array.from(list.querySelectorAll(':scope > .breadcrumb-ancestor'));
  #|  return ancestors.indexOf(row) < count;
  #|}

///|
extern "js" fn focus_breadcrumb_trigger(nav : String, trigger : String) -> Unit =
  #|(nav, trigger) => {
  #|  const button = document.getElementById(trigger);
  #|  const fallback = document.getElementById(nav)?.querySelector(
  #|    '.breadcrumb-current > a, .breadcrumb-root > a[aria-current="page"]');
  #|  (button?.getClientRects().length ? button : fallback)?.focus({ preventScroll: true });
  #|}
