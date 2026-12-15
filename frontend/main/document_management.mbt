///|
#derive(Eq)
struct DocumentManagement {
  busy : Bool
  error : String
  unavailable : Bool
  confirm : Document?
  trash : Array[Document]
  loading_trash : Bool
}

///|
#derive(Eq, @json.FromJson)
struct TrashDocuments {
  documents : Array[Document]
}

///|
enum DocumentManagementMsg {
  AskTrash(Document, String)
  CancelTrash
  ConfirmTrash
  TrashedDocument(Response)
  RestoreDocument(String)
  RestoredDocument(Response)
  LoadTrash
  LoadedTrash(Response)
  MoveDocument(String, String)
  SortFolderDocuments(String)
  SavedDocumentOrder(Response)
  UpdateSpaceStructure((SpaceData) -> SpaceData)
  RefreshDocuments
  RefreshedDocuments(Int32, Response)
  CheckActiveDocument(String, Response)
}

///|
let trash_dialog_id = "document-trash-confirm"

///|
suberror DocumentManagementBinding {
  DocumentManagementBinding(
    @rabbita.Emit[DocumentManagementMsg],
    @rabbita.Emit[FolderMsg],
    @rabbita.Emit[(String, Bool)],
    Ref[FolderIndex],
  )
}

///|
fn load_document_management(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  guard payload is DocumentManagementBinding(documents, folders, expand, index) else {
    return None
  }
  let mut document_tagger = documents
  let mut folder_tagger = folders
  let mut expand_tagger = expand
  let reveal = id => scheduler.add(expand_tagger((id, true)))
  let stop = listen_sortable_list(
    "documents",
    (id, _, before, _) => {
      scheduler.add(document_tagger(MoveDocument(id, before)))
    },
    (id, folder, before) => {
      scheduler.add(folder_tagger(DropDocumentInFolder(id, folder, before)))
    },
    reveal,
    (_, _) => true,
  )
  let place_folder = (id, parent, before, dragged) => {
    scheduler.add(folder_tagger(PlaceFolderItem(id, parent, before, dragged)))
  }
  let stop_folders = listen_sortable_list(
    "folders",
    place_folder,
    (id, parent, before) => place_folder(id, parent, before, true),
    reveal,
    (id, parent) => index.val.can_place(id, sort_folder_id(parent)),
  )
  let menu_stop = listen_document_menus()
  Some({
    unload: _ => {
      stop()
      stop_folders()
      menu_stop()
    },
    update_tagger: payload => {
      if payload is DocumentManagementBinding(documents, folders, expand, _) {
        document_tagger = documents
        folder_tagger = folders
        expand_tagger = expand
      }
    },
  })
}

///|
fn document_management_component(
  space : String,
  owner : String,
  data : @rabbita.Val[LoadState[SpaceData]],
  refresh : @rabbita.Emit[ResourceMsg[SpaceData]],
  language : @rabbita.Val[String],
  expired : @rabbita.Cmd,
  forget : @rabbita.Emit[OpenDocumentMsg],
) -> (@rabbita.Val[DocumentManagement], @rabbita.Emit[DocumentManagementMsg]) {
  let generation : Ref[Int32] = { val: 0, }
  let refreshing : Ref[Int32?] = { val: None, }
  let current : Ref[SpaceData?] = { val: None, }
  let previous : Ref[(String?, Array[String])] = { val: (None, []), }
  let (state, emit) = @rabbita.create_state_with_input(
    input=language,
    init=(emit, _) => {
      (
        DocumentManagement::{
          busy: false,
          error: "",
          unavailable: false,
          confirm: None,
          trash: [],
          loading_trash: pathname() == "/spaces/" + space + "/trash",
        },
        if pathname() == "/spaces/" + space + "/trash" {
          request(
            "/api/spaces/" + space + "/trash",
            "GET",
            Json::null(),
            emit.map(response => LoadedTrash(response)),
            owner~,
          )
        } else {
          @rabbita.none
        },
      )
    },
    update=(state, language, msg, emit) => {
      fn save_order(
        folder : String?,
        siblings : Array[String],
        order : Array[String],
        settle : @rabbita.Cmd,
      ) -> (DocumentManagement, @rabbita.Cmd) {
        generation.val += 1
        previous.val = (folder, siblings)
        (
          { ..state, busy: true, error: "", unavailable: false, },
          @rabbita.batch([
            refresh(Modify(data => data.reorder_in(folder, order))),
            request(
              "/api/spaces/" + space + "/documents/order",
              "PUT",
              { "documents": Json(order), "folder_id": folder_id_json(folder) },
              emit.map(response => SavedDocumentOrder(response)),
              owner~,
            ),
            settle,
          ]),
        )
      }
      match msg {
        AskTrash(document, opener) if !state.busy && state.confirm is None =>
          (
            { ..state, confirm: Some(document), error: "", unavailable: false, },
            @modal.show(trash_dialog_id, opener~),
          )
        CancelTrash if !state.busy && state.confirm is Some(_) =>
          ({ ..state, confirm: None, error: "", }, @rabbita.none)
        ConfirmTrash if !state.busy => {
          guard state.confirm is Some(doc) else {
            return (state, @rabbita.none)
          }
          generation.val += 1
          if !navigation_allowed() {
            return (state, @rabbita.none)
          }
          (
            { ..state, busy: true, error: "", },
            request(
              "/api/documents/" + encoded(doc.id),
              "DELETE",
              Json::null(),
              emit.map(response => TrashedDocument(response)),
              owner~,
            ),
          )
        }
        TrashedDocument(response) => {
          if response.status == 401 {
            return (
              { ..state, busy: false, confirm: None, },
              @rabbita.batch([@modal.close(trash_dialog_id), expired]),
            )
          }
          if response.status == 204 {
            guard state.confirm is Some(doc) else {
              return ({ ..state, busy: false, }, @rabbita.none)
            }
            let parent = current.val.bind(data => {
              data.folder_index().locations.get(doc.id)
            })
            return (
              { ..state, busy: false, confirm: None, error: "", },
              @rabbita.batch([
                @modal.close(trash_dialog_id),
                forget(ForgetDocument(encoded(doc.id))),
                @toast.show(
                  "documents:trashed:" + space,
                  @i18n.text(language, "documents.trashed"),
                  tone=Success,
                ),
                @rabbita.perform(_ => @rabbita.none, () => {
                  try {
                    local_transaction(
                      "remove",
                      cache_key(owner, "/api/documents/" + encoded(doc.id)),
                      "",
                    ).wait()
                    |> ignore
                    local_transaction(
                      "remove",
                      cache_key(owner, "/api/spaces/" + space + "/documents"),
                      "",
                    ).wait()
                    |> ignore
                  } catch {
                    _ => ()
                  }
                }),
                refresh(
                  Modify(data => {
                    ..data,
                    documents: data.documents.filter(item => item.id != doc.id),
                    structure: Some(data.folder_index().file(doc.id, None)),
                  }),
                ),
                if document_id(pathname()) == Some(encoded(doc.id)) {
                  @nav.replace_url(workspace_folder_path(space, parent))
                } else {
                  @rabbita.none
                },
                emit(LoadTrash),
              ]),
            )
          }
          (
            { ..state, busy: false, error: account_response_error(response), },
            @rabbita.none,
          )
        }
        LoadTrash =>
          (
            { ..state, loading_trash: true, },
            request(
              "/api/spaces/" + space + "/trash",
              "GET",
              Json::null(),
              emit.map(response => LoadedTrash(response)),
              owner~,
            ),
          )
        LoadedTrash(response) => {
          if response.status == 401 {
            return ({ ..state, loading_trash: false, }, expired)
          }
          if response.status == 200 {
            let list : TrashDocuments? = Some(@json.from_json(response.data)) catch {
              _ => None
            }
            if list is Some(list) {
              return (
                {
                  ..state,
                  trash: list.documents,
                  loading_trash: false,
                  error: "",
                },
                @rabbita.none,
              )
            }
          }
          (
            {
              ..state,
              loading_trash: false,
              error: account_response_error(response),
            },
            @rabbita.none,
          )
        }
        RestoreDocument(id) if !state.busy => {
          generation.val += 1
          (
            { ..state, busy: true, error: "", },
            request(
              "/api/documents/" + encoded(id) + "/restore",
              "POST",
              Json::null(),
              emit.map(response => RestoredDocument(response)),
              owner~,
            ),
          )
        }
        RestoredDocument(response) => {
          if response.status == 401 {
            return ({ ..state, busy: false, }, expired)
          }
          if response.status == 200 {
            return (
              { ..state, busy: false, error: "", },
              @rabbita.batch([
                @toast.show(
                  "documents:restored:" + space,
                  @i18n.text(language, "documents.restored"),
                  tone=Success,
                ),
                emit(LoadTrash),
                emit(RefreshDocuments),
              ]),
            )
          }
          (
            { ..state, busy: false, error: account_response_error(response), },
            @rabbita.none,
          )
        }
        MoveDocument(id, before) if !state.busy => {
          guard current.val is Some(data) &&
            data.documents.iter().any(doc => doc.id == id) else {
            return (state, @rabbita.none)
          }
          let folder = data.folder_index().locations.get(id)
          let siblings = data.documents_in(folder).map(doc => doc.id)
          let order : Array[String] = []
          for item in siblings {
            if item == before {
              order.push(id)
            }
            if item != id {
              order.push(item)
            }
          }
          if before.is_empty() {
            order.push(id)
          }
          if order.length() != siblings.length() || order == siblings {
            return (state, @rabbita.none)
          }
          save_order(
            folder,
            siblings,
            order,
            @cmd.custom_cmd(
              _ => settle_sortable("documents", id),
              kind=@cmd.after_render,
            ),
          )
        }
        SortFolderDocuments(id) if !state.busy => {
          guard current.val is Some(data) &&
            data.folder_index().find(id) is Some(_) else {
            return (state, @rabbita.none)
          }
          let folder = Some(id)
          let documents = data.documents_in(folder)
          guard documents.length() > 1 else { return (state, @rabbita.none) }
          let siblings = documents.map(doc => doc.id)
          let compare = document_title_collator(@i18n.locale(language).tag)
          documents
          .mut_view()
          .stable_sort_by((a, b) => compare(a.title, b.title))
          let order = documents.map(doc => doc.id)
          if order == siblings {
            return (
              { ..state, error: "", },
              @toast.show(
                "documents:order:" + space,
                @i18n.text(language, "folders.alreadySorted"),
                tone=Info,
              ),
            )
          }
          save_order(folder, siblings, order, @rabbita.none)
        }
        SavedDocumentOrder(response) => {
          if response.status == 401 {
            return ({ ..state, busy: false, }, expired)
          }
          if response.status == 200 {
            (
              { ..state, busy: false, },
              @toast.show(
                "documents:order:" + space,
                @i18n.text(
                  language,
                  if previous.val.0 is Some(_) {
                    "folders.orderSaved"
                  } else {
                    "documents.orderSaved"
                  },
                ),
                tone=Success,
              ),
            )
          } else {
            let (folder, order) = previous.val
            (
              { ..state, busy: false, error: "documentOrderSave", },
              @rabbita.batch([
                refresh(Modify(data => data.reorder_in(folder, order))),
                emit(RefreshDocuments),
              ]),
            )
          }
        }
        UpdateSpaceStructure(change) => {
          generation.val += 1
          (state, refresh(Modify(change)))
        }
        RefreshDocuments if !state.busy &&
          refreshing.val != Some(generation.val) => {
          let version = generation.val
          refreshing.val = Some(version)
          (
            state,
            request(
              "/api/spaces/" + space + "/documents",
              "GET",
              Json::null(),
              emit.map(response => RefreshedDocuments(version, response)),
              owner~,
            ),
          )
        }
        RefreshedDocuments(version, response) => {
          if refreshing.val == Some(version) {
            refreshing.val = None
          }
          if state.busy || version != generation.val {
            return (state, @rabbita.none)
          }
          if response.status == 401 {
            return (state, expired)
          }
          if response.status == 404 || response.status == 403 {
            return (
              state,
              @rabbita.batch([
                refresh(Resolved(response)),
                cache_space_documents(
                  owner,
                  "/api/spaces/" + space + "/documents",
                  Json::null(),
                ),
              ]),
            )
          }
          if response.status == 200 {
            let next : SpaceData? = Some(@json.from_json(response.data)) catch {
              _ => None
            }
            if next is Some(next) {
              return (
                state,
                @rabbita.batch([
                  refresh(Modify(_ => next)),
                  cache_space_documents(
                    owner,
                    "/api/spaces/" + space + "/documents",
                    response.data,
                  ),
                  if document_id(pathname()) is Some(current) &&
                    !next.documents
                    .iter()
                    .any(doc => encoded(doc.id) == current) {
                    request(
                      "/api/documents/" + current,
                      "GET",
                      Json::null(),
                      emit.map(response => {
                        CheckActiveDocument(current, response)
                      }),
                      owner~,
                    )
                  } else {
                    @rabbita.none
                  },
                ]),
              )
            }
          }
          (state, @rabbita.none)
        }
        CheckActiveDocument(current, response) if response.status == 404 &&
          document_id(pathname()) == Some(current) =>
          (
            { ..state, unavailable: true, },
            @nav.replace_url("/spaces/" + space),
          )
        _ => (state, @rabbita.none)
      }
    },
    subscriptions=(_, _, emit) => {
      foreground_refresh(
        "space-documents:" + space,
        20000,
        emit.map(_ => RefreshDocuments),
      )
    },
  )
  (
    state.map2(data, (state, data) => {
      current.val = match data {
        Ready(data) => Some(data)
        _ => None
      }
      state
    }),
    emit,
  )
}

///|
fn document_grip(
  doc : Document,
  language : String,
  busy : Bool,
  has_folders : Bool,
) -> @html.Html {
  workspace_item_grip(
    @i18n.text(language, "documents.reorder", params={ "title": doc.title }),
    @i18n.text(
      language,
      if has_folders {
        "folders.documentDragHint"
      } else {
        "documents.reorderHint"
      },
    ),
    busy,
  )
}

///|
fn workspace_item_grip(
  label : String,
  hint : String,
  busy : Bool,
) -> @html.Html {
  button(
    type_="button",
    class="document-grip",
    attrs=Attrs::build()
      .attribute("data-sort-handle", "")
      .aria_label(label)
      .aria_keyshortcuts("ArrowUp ArrowDown")
      .aria_disabled(busy.to_string())
      .data_set("tooltip", hint),
    icon("grip"),
  )
}

///|
fn workspace_order_action(
  direction : String,
  enabled : Bool,
  language : String,
) -> @html.Html {
  button(
    type_="button",
    class="document-action-item",
    disabled=!enabled,
    attrs=Attrs::build().data_set("sort-step", direction),
    [
      icon("arrow-" + direction),
      span(
        @i18n.text(
          language,
          if direction == "up" {
            "documents.moveUp"
          } else {
            "documents.moveDown"
          },
        ),
      ),
    ],
  )
}

///|
fn document_actions(
  doc : Document,
  language : String,
  busy : Bool,
  emit : @rabbita.Emit[DocumentManagementMsg],
  location : String,
  move_steps~ : Array[(String, Bool)] = [],
  file~ : @rabbita.Emit[(Document, String)]? = None,
  export_emit? : @rabbita.Emit[ExportMsg],
) -> @html.Html {
  let id = "document-actions-" + location + "-" + doc.id
  workspace_item_actions(
    id,
    doc.title,
    language,
    [
      a(class="document-action-item", href="/documents/" + encoded(doc.id), [
        icon("document"),
        span(@i18n.text(language, "documents.open")),
      ]),
      if export_emit is Some(export_emit) {
        export_menu_action(doc.id, id + "-trigger", language, export_emit)
      } else {
        nothing
      },
      ..move_steps.map(step => {
        let (direction, enabled) = step
        workspace_order_action(direction, enabled && !busy, language)
      }),
      if file is Some(file) {
        button(
          type_="button",
          class="document-action-item",
          disabled=busy,
          on_click=file((doc, id + "-trigger")),
          [icon("folder"), span(@i18n.text(language, "folders.moveDocument"))],
        )
      } else {
        nothing
      },
      button(
        type_="button",
        class="document-action-item danger",
        disabled=busy,
        attrs=Attrs::build()
          .aria_haspopup("dialog")
          .aria_controls(trash_dialog_id),
        on_click=emit(AskTrash(doc, id + "-trigger")),
        [icon("trash"), span(@i18n.text(language, "documents.moveToTrash"))],
      ),
    ],
  )
}

///|
fn workspace_item_actions(
  id : String,
  title : String,
  language : String,
  items : Array[@html.Html],
  alternate_icon~ : String? = None,
) -> @html.Html {
  workspace_actions_menu(
    id,
    @i18n.text(language, "documents.actionsFor", params={ "title": title }),
    @i18n.text(language, "documents.actions"),
    items,
    alternate_icon~,
  )
}

///|
fn workspace_actions_menu(
  id : String,
  label : String,
  tooltip : String,
  items : Array[@html.Html],
  trigger_icon~ : String = "more",
  trigger_class~ : String = "document-more",
  alternate_icon~ : String? = None,
  on_trigger~ : @rabbita.Cmd = @rabbita.none,
) -> @html.Html {
  div(class="document-actions", [
    button(
      type_="button",
      id=id + "-trigger",
      class=trigger_class,
      on_click=on_trigger,
      style=["anchor-name:--" + id],
      attrs=Attrs::build()
        .aria_label(label)
        .aria_controls(id)
        .aria_expanded("false")
        .attribute("commandfor", id)
        .attribute("command", "toggle-popover")
        .data_set("document-menu-trigger", "")
        .data_set("tooltip", tooltip),
      match alternate_icon {
        Some(alternate) =>
          @html.fragment([
            span(class="document-more-alternate-icon", icon(alternate)),
            span(class="document-more-primary-icon", icon(trigger_icon)),
          ])
        None => icon(trigger_icon)
      },
    ),
    div(
      id~,
      class="document-actions-panel",
      style=["position-anchor:--" + id],
      attrs=Attrs::build().popover("auto").attribute("data-document-menu", id),
      items,
    ),
  ])
}

///|
fn document_management_feedback(
  state : DocumentManagement,
  language : String,
  emit : @rabbita.Emit[DocumentManagementMsg],
) -> @html.Html {
  div(class="document-management-feedback", [
    @modal.confirm(
      trash_dialog_id,
      @i18n.text(language, "documents.trashConfirm", params={
        "title": state.confirm.map(doc => doc.title).unwrap_or(""),
      }),
      @i18n.text(language, "documents.trashHint"),
      @i18n.text(language, "action.cancel"),
      @i18n.text(language, "documents.moveToTrash"),
      emit(CancelTrash),
      emit(ConfirmTrash),
      busy=state.busy,
      error=if state.confirm is Some(_) {
        error_banner(language, state.error)
      } else {
        nothing
      },
      fallback_focus="workspace-main",
    ),
    if state.confirm is None {
      error_banner(language, state.error)
    } else {
      nothing
    },
    if state.unavailable {
      p(
        class="document-management-notice",
        attrs=Attrs::build().role("status"),
        @i18n.text(language, "documents.noLongerAvailable"),
      )
    } else {
      nothing
    },
  ])
}

///|
fn document_trash_view(
  state : DocumentManagement,
  language : String,
  emit : @rabbita.Emit[DocumentManagementMsg],
) -> @html.Html {
  section(class="workspace-content document-trash-view", [
    div(class="workspace-heading", [
      span(class="heading-icon", icon("trash")),
      h1(@i18n.text(language, "documents.trash")),
      p(@i18n.text(language, "documents.trashDescription")),
    ]),
    if state.loading_trash {
      loading_view(language, false)
    } else if state.trash.is_empty() {
      div(class="empty-state", [
        icon("trash"),
        h2(@i18n.text(language, "documents.trashEmpty")),
      ])
    } else {
      div(
        class="trash-document-list",
        state.trash.map(doc => {
          div(class="trash-document-row", [
            span(class="file-icon", icon("document")),
            div(class="trash-document-copy", [
              @html.strong(doc.title),
              p(doc.author),
            ]),
            button(
              type_="button",
              class="secondary-button",
              disabled=state.busy,
              on_click=emit(RestoreDocument(doc.id)),
              @i18n.text(language, "documents.restore"),
            ),
          ])
        }),
      )
    },
    error_banner(language, state.error),
  ])
}

///|
extern "js" fn listen_document_menus() -> () -> Unit =
  #|() => {
  #|  const controller = new AbortController(), { signal } = controller;
  #|  const on = (type, listener) => document.addEventListener(type, listener, { capture: true, signal });
  #|  const panelSelector = '[data-document-menu]';
  #|  const triggerSelector = '[data-document-menu-trigger]';
  #|  const itemSelector = 'a[href], button:not(:disabled)';
  #|  const triggerFor = panel => document.getElementById(panel.id + '-trigger');
  #|  const panelFor = trigger => document.getElementById(trigger.getAttribute('commandfor'));
  #|  const items = panel => [...panel.querySelectorAll(itemSelector)].filter(item => item.getClientRects().length);
  #|  const open = panel => panel.matches(':popover-open');
  #|  const enter = new WeakSet();
  #|  const nativeInvoker = 'commandForElement' in HTMLButtonElement.prototype;
  #|  const anchored = CSS.supports('top:anchor(bottom)');
  #|  function position(panel) {
  #|    if (anchored) return;
  #|    const trigger = triggerFor(panel);
  #|    if (!trigger) return;
  #|    const { right, bottom } = trigger.getBoundingClientRect();
  #|    panel.style.left = Math.max(8, Math.min(innerWidth - panel.offsetWidth - 8, right - panel.offsetWidth)) + 'px';
  #|    panel.style.top = Math.max(8, Math.min(innerHeight - panel.offsetHeight - 8, bottom + 4)) + 'px';
  #|  }
  #|  on('toggle', event => {
  #|    const panel = event.target;
  #|    if (!(panel instanceof Element) || !panel.matches(panelSelector)) return;
  #|    const shown = event.newState === 'open';
  #|    triggerFor(panel)?.setAttribute('aria-expanded', String(shown));
  #|    if (shown) {
  #|      position(panel);
  #|      if (enter.delete(panel)) items(panel)[0]?.focus();
  #|    } else {
  #|      enter.delete(panel);
  #|    }
  #|  });
  #|  on('click', event => {
  #|    const target = event.target instanceof Element ? event.target : null;
  #|    const panel = target?.closest(panelSelector);
  #|    if (panel && open(panel) && target.closest(itemSelector)) {
  #|      panel.hidePopover();
  #|      triggerFor(panel)?.focus({ preventScroll: true });
  #|    }
  #|    const trigger = target?.closest(triggerSelector);
  #|    if (!trigger || trigger.disabled) return;
  #|    const triggeredPanel = panelFor(trigger);
  #|    if (!triggeredPanel) return;
  #|    if (event.detail === 0 && !open(triggeredPanel)) enter.add(triggeredPanel);
  #|    if (!nativeInvoker) {
  #|      event.preventDefault();
  #|      if (open(triggeredPanel)) triggeredPanel.hidePopover();
  #|      else triggeredPanel.showPopover({ source: trigger });
  #|    }
  #|  });
  #|  on('keydown', event => {
  #|    const target = event.target instanceof Element ? event.target : null;
  #|    const trigger = target?.closest(triggerSelector);
  #|    const { key } = event;
  #|    if (trigger && !trigger.disabled && (key === 'ArrowDown' || key === 'ArrowUp')) {
  #|      const panel = panelFor(trigger);
  #|      if (!panel) return;
  #|      event.preventDefault();
  #|      if (!open(panel)) panel.showPopover({ source: trigger });
  #|      const options = items(panel);
  #|      options.at(key === 'ArrowUp' ? -1 : 0)?.focus();
  #|      return;
  #|    }
  #|    const panel = target?.closest(panelSelector);
  #|    if (!panel || !open(panel)) return;
  #|    if (key === 'Escape') {
  #|      event.preventDefault();
  #|      event.stopImmediatePropagation();
  #|      panel.hidePopover();
  #|      triggerFor(panel)?.focus();
  #|    } else if (['ArrowDown', 'ArrowUp', 'Home', 'End'].includes(key)) {
  #|      const options = items(panel);
  #|      if (options.length === 0) return;
  #|      event.preventDefault();
  #|      const current = options.indexOf(document.activeElement);
  #|      const next = key === 'Home' ? 0 : key === 'End' ? options.length - 1
  #|        : (current + (key === 'ArrowUp' ? -1 : 1) + options.length) % options.length;
  #|      options[next].focus();
  #|    }
  #|  });
  #|  on('focusin', event => {
  #|    for (const panel of document.querySelectorAll(panelSelector + ':popover-open')) {
  #|      if (event.target !== triggerFor(panel) && !panel.contains(event.target)) panel.hidePopover();
  #|    }
  #|  });
  #|  const update = () => document.querySelectorAll(panelSelector + ':popover-open').forEach(position);
  #|  window.addEventListener('resize', update, { signal });
  #|  window.addEventListener('scroll', update, { signal, capture: true });
  #|  return () => controller.abort();
  #| }
