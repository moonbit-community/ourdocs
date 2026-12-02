///|
let default_open_document_limit = 5

///|
#derive(Eq)
priv struct OpenDocumentState {
  recent : Array[String]
  limit : Int32
  pinned : Array[Document]
  pins_busy : Bool
  history : Array[OpenedDocument]
}

///|
#derive(Eq, @json.FromJson)
priv struct OpenedDocument {
  id : String
  title : String
}

///|
let empty_open_documents : OpenDocumentState = {
  recent: [],
  pinned: [],
  pins_busy: false,
  history: [],
  limit: default_open_document_limit,
}

///|
priv enum OpenDocumentMsg {
  VisitDocument(String)
  CloseDocument(String)
  ForgetDocument(String)
  TogglePinned(String)
  ReorderPinned(String, String)
  PinnedDocumentsLoaded(PinnedDocumentRequest, Response)
  RefreshRecentDocuments
  RecentDocumentsLoaded(RecentDocumentRequest, Response)
  SetOpenDocumentLimit(Int32)
}

///|
priv enum PinnedDocumentRequest {
  ReadPins
  Pin(String)
  Unpin(String, Set[String])
  MovePin(String, String)
}

///|
priv enum RecentDocumentRequest {
  ReadRecent
  RecordRecent(String)
  ImportRecent(Json)
}

///|
extern "js" fn legacy_recent_document_ids(owner : String) -> String =
  #|(owner) => {
  #|  try {
  #|    const history = JSON.parse(localStorage.getItem('ourdocs.document-history:' + owner) ?? '[]');
  #|    if (!Array.isArray(history)) return '[]';
  #|    const ids = [];
  #|    for (const entry of history.slice(0, 30)) {
  #|      if (typeof entry?.id !== 'string') continue;
  #|      try { ids.push(decodeURIComponent(entry.id)); } catch {}
  #|    }
  #|    return JSON.stringify(ids);
  #|  } catch { return '[]'; }
  #|}

///|
extern "js" fn clear_legacy_recent_documents(owner : String) -> Unit =
  #|(owner) => {
  #|  try { localStorage.removeItem('ourdocs.document-history:' + owner); } catch {}
  #|}

///|
fn open_document_eviction(
  recent : Array[String],
  id : String,
  limit : Int32,
) -> String? {
  if recent.length() >= limit && !recent.contains(id) {
    recent.last()
  } else {
    None
  }
}

///|
fn document_navigation_allowed(open : OpenDocumentState, path : String) -> Bool {
  match document_id(path) {
    Some(id) if open.is_pinned(id) => true
    Some(id) =>
      match open_document_eviction(open.unpinned(), id, open.limit) {
        Some(oldest) => document_close_allowed(oldest)
        None => true
      }
    None => navigation_allowed()
  }
}

///|
extern "js" fn document_close_allowed(id : String) -> Bool =
  #|(id) => {
  #|  const dirty = window[Symbol.for('ourdocs.unsaved')];
  #|  if (!dirty || ![...dirty].some(([key, value]) => value &&
  #|      (key === 'title:' + id || key === 'images:' + id || key.startsWith('document:' + id + ':')))) return true;
  #|  return window.confirm(window[Symbol.for('ourdocs.leave-message')]);
  #|}

///|
fn OpenDocumentState::is_pinned(self : OpenDocumentState, id : String) -> Bool {
  self.pinned.iter().any(doc => encoded(doc.id) == id)
}

///|
fn OpenDocumentState::unpinned(self : OpenDocumentState) -> Array[String] {
  self.recent.filter(id => !self.is_pinned(id))
}

///|
fn OpenDocumentState::trim_unpinned(
  self : OpenDocumentState,
  limit : Int32,
  confirmed~ : Set[String] = Set([]),
) -> OpenDocumentState? {
  let unpinned = self.unpinned()
  let closing = unpinned[unpinned.length().min(limit):]
  guard closing
    .iter()
    .all(id => confirmed.contains(id) || document_close_allowed(id)) else {
    return None
  }
  let closing = Set::from_array(closing.to_owned())
  Some({
    ..self,
    limit,
    recent: self.recent.filter(id => !closing.contains(id)),
  })
}

///|
fn request_pinned_documents(
  change : PinnedDocumentRequest,
  owner : String,
  emit : @rabbita.Emit[OpenDocumentMsg],
) -> @rabbita.Cmd {
  let mut method_ = "POST"
  let body : Json = match change {
    ReadPins => {
      method_ = "GET"
      Json::null()
    }
    Pin(id) => { "action": "pin", "id": decode_url_component(id) }
    Unpin(id, _) => { "action": "unpin", "id": decode_url_component(id) }
    MovePin(id, before) =>
      {
        "action": "move",
        "id": decode_url_component(id),
        "before": if before.is_empty() {
          Json::null()
        } else {
          Json(decode_url_component(before))
        },
      }
  }
  request(
    "/api/account/pinned-documents",
    method_,
    body,
    emit.map(response => PinnedDocumentsLoaded(change, response)),
    owner~,
  )
}

///|
extern "js" fn decode_url_component(id : String) -> String =
  #|(id) => { try { return decodeURIComponent(id); } catch { return id; } }

///|
priv suberror PinnedDocumentSorting {
  PinnedDocumentSorting(@rabbita.Emit[OpenDocumentMsg])
}

///|
fn load_pinned_sorting(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  guard payload is PinnedDocumentSorting(initial) else { return None }
  let mut emit = initial
  let stop = listen_sortable_list(
    "pinned-documents",
    (id, _, before, _) => scheduler.add(emit(ReorderPinned(id, before))),
    (_, _, _) => (),
    _ => (),
    (_, _) => true,
  )
  Some({
    unload: _ => stop(),
    update_tagger: payload => {
      if payload is PinnedDocumentSorting(next) {
        emit = next
      }
    },
  })
}

///|
fn open_documents_component(
  path : @rabbita.Val[String],
  space : @rabbita.Val[String],
  open_ids : Ref[OpenDocumentState],
  owner : String,
  expired : @rabbita.Cmd,
  language : @rabbita.Val[String],
) -> (@rabbita.Val[OpenDocumentState], @rabbita.Emit[OpenDocumentMsg]) {
  // Serialize visits within this tab so rapid switching keeps navigation order.
  let pending : Array[RecentDocumentRequest] = []
  let in_flight : Ref[Bool] = { val: false, }
  fn next_request(emit : @rabbita.Emit[OpenDocumentMsg]) -> @rabbita.Cmd {
    guard !in_flight.val && !pending.is_empty() else { return @rabbita.none }
    let next = pending.remove(0)
    let base = "/api/account/recent-documents"
    let (path, method_, body) = match next {
      ReadRecent => (base, "GET", Json::null())
      RecordRecent(id) => (base + "/" + id, "POST", Json::null())
      ImportRecent(ids) => (base, "PUT", ids)
    }
    in_flight.val = true
    request(
      path,
      method_,
      body,
      emit.map(response => RecentDocumentsLoaded(next, response)),
      owner~,
    )
  }
  @rabbita.create_state_with_input(
    input=path.map3(space, language, (path, space, language) => {
      (document_id(path), space, language)
    }),
    init=(emit, input) => {
      let recent = match input.0 {
        Some(id) => [id]
        None => []
      }
      let state = {
        ..empty_open_documents,
        recent,
        pins_busy: true,
        limit: read_open_document_limit(owner),
      }
      open_ids.val = state
      let legacy = @json.parse(legacy_recent_document_ids(owner)) catch {
        _ => Json::null()
      }
      if legacy is Array(ids) && !ids.is_empty() {
        pending.push(ImportRecent(legacy))
      }
      pending.push(input.0.map(id => RecordRecent(id)).unwrap_or(ReadRecent))
      (
        state,
        @rabbita.batch([
          next_request(emit),
          request_pinned_documents(ReadPins, owner, emit),
        ]),
      )
    },
    update=(state, input, msg, emit) => {
      let (active, space, language) = input
      let (next, command) = match msg {
        VisitDocument(id) if active == Some(id) => {
          let unpinned = state.unpinned()
          let pinned = state.is_pinned(id)
          let oldest = if pinned {
            None
          } else {
            open_document_eviction(unpinned, id, state.limit)
          }
          let recent = [
            id,
            ..state.recent.filter(open => open != id && Some(open) != oldest),
          ]
          pending.push(RecordRecent(id))
          ({ ..state, recent, }, next_request(emit))
        }
        TogglePinned(id) if !state.pins_busy => {
          let change = if state.is_pinned(id) {
            let unpinned = {
              ..state,
              pinned: state.pinned.filter(doc => encoded(doc.id) != id),
            }
            guard unpinned.trim_unpinned(state.limit) is Some(kept) else {
              return (state, @rabbita.none)
            }
            let confirmed = Set::from_array(
              state.recent.filter(id => !kept.recent.contains(id)),
            )
            Unpin(id, confirmed)
          } else {
            Pin(id)
          }
          (
            { ..state, pins_busy: true, },
            request_pinned_documents(change, owner, emit),
          )
        }
        ReorderPinned(id, before) if !state.pins_busy &&
          state.is_pinned(id) &&
          id != before =>
          (
            { ..state, pins_busy: true, },
            request_pinned_documents(MovePin(id, before), owner, emit),
          )
        PinnedDocumentsLoaded(change, response) => {
          let idle = { ..state, pins_busy: false, }
          if response.status == 401 {
            return (idle, expired)
          }
          let settle = match change {
            MovePin(id, _) =>
              @cmd.custom_cmd(
                _ => settle_sortable("pinned-documents", id),
                kind=@cmd.after_render,
              )
            _ => @rabbita.none
          }
          let documents : Array[Document]? = if response.status == 200 {
            Some(@json.from_json(response.data)) catch {
              _ => None
            }
          } else {
            None
          }
          if documents is Some(pinned) {
            let updated = { ..idle, pinned, }
            let confirmed = if change is Unpin(_, confirmed) {
              confirmed
            } else {
              Set([])
            }
            (
              updated.trim_unpinned(state.limit, confirmed~).unwrap_or(updated),
              settle,
            )
          } else {
            let error = if change is ReadPins {
              @rabbita.none
            } else {
              @toast.show(
                "navigation:pinned-documents",
                @i18n.text(language, "navigation.pinnedDocumentsSaveFailed"),
                tone=Error,
              )
            }
            (idle, @rabbita.batch([settle, error]))
          }
        }
        CloseDocument(id) if state.recent.contains(id) &&
          document_close_allowed(id) => {
          let next = {
            ..state,
            recent: state.recent.filter(open => open != id),
          }
          let other = next.recent.get(0)
          let focus = @cmd.custom_cmd(
            _ => focus_open_document(other.unwrap_or("")),
            kind=@cmd.after_render,
          )
          let navigate = if active == Some(id) {
            @nav.replace_url(
              other
              .map(id => "/documents/" + id)
              .unwrap_or(workspace_folder_path(space, None)),
            )
          } else {
            @rabbita.none
          }
          (next, @rabbita.batch([navigate, focus]))
        }
        SetOpenDocumentLimit(limit) if limit >= 1 &&
          limit <= 20 &&
          limit != state.limit => {
          guard state.trim_unpinned(limit) is Some(next) else {
            return (state, @rabbita.none)
          }
          save_open_document_limit(owner, limit)
          (next, @rabbita.none)
        }
        ForgetDocument(id) =>
          (
            {
              ..state,
              recent: state.recent.filter(open => open != id),
              pinned: state.pinned.filter(doc => encoded(doc.id) != id),
            },
            @rabbita.none,
          )
        RefreshRecentDocuments => {
          if !(pending.last() is Some(ReadRecent)) {
            pending.push(ReadRecent)
          }
          (state, next_request(emit))
        }
        RecentDocumentsLoaded(visit, response) => {
          in_flight.val = false
          if response.status == 401 {
            pending.clear()
            return (state, expired)
          }
          if response.status == 404 &&
            visit is RecordRecent(_) &&
            pending.is_empty() {
            pending.push(ReadRecent)
          }
          if response.status == 200 && visit is ImportRecent(_) {
            clear_legacy_recent_documents(owner)
          }
          let history : Array[OpenedDocument] = if response.status == 200 {
            @json.from_json(response.data) catch {
              _ => state.history
            }
          } else {
            state.history
          }
          ({ ..state, history, }, next_request(emit))
        }
        _ => (state, @rabbita.none)
      }
      let motion = if (
          state.recent != next.recent || state.pinned != next.pinned
        ) &&
        !(msg is PinnedDocumentsLoaded(ReadPins, _)) {
        quick_access_motion(state, next)
      } else {
        @rabbita.none
      }
      open_ids.val = next
      (next, @rabbita.batch([command, motion]))
    },
    subscriptions=(state, _, emit) => {
      if state.pinned.length() > 1 {
        @sub.custom_sub(
          "pinned-documents",
          Local,
          PinnedDocumentSorting(emit),
          @sub.SubLoader(load_pinned_sorting),
        )
      } else {
        @sub.none
      }
    },
  )
}

///|
fn quick_access_motion(
  before : OpenDocumentState,
  after : OpenDocumentState,
) -> @rabbita.Cmd {
  let old_pins = before.pinned.map(doc => encoded(doc.id))
  let new_pins = after.pinned.map(doc => encoded(doc.id))
  let old_open = before.unpinned()
  let new_open = after.unpinned()
  guard old_pins != new_pins || old_open != new_open else {
    return @rabbita.none
  }
  let ids : Array[String] = [..new_pins, ..new_open]
  let play = capture_quick_access_motion(FixedArray::from_array(ids))
  @cmd.custom_cmd(_ => play(), kind=@cmd.after_render)
}

///|
extern "js" fn capture_quick_access_motion(
  ids : FixedArray[String],
) -> () -> Unit =
  #|(ids) => {
  #|  const viewport = document.querySelector('.sidebar-open-document-lists');
  #|  const shelf = viewport?.closest('.sidebar-open-documents');
  #|  const reduce = matchMedia('(prefers-reduced-motion: reduce)');
  #|  if (!shelf?.getClientRects().length || reduce.matches) return () => {};
  #|
  #|  const pending = Symbol.for('ourdocs.quick-access-motion');
  #|  shelf[pending]?.();
  #|  const exits = shelf.querySelector('.sidebar-open-list-exits');
  #|  exits.replaceChildren();
  #|  const rows = () => Array.from(viewport.querySelectorAll(':scope > ul > li'), row => ({
  #|    row,
  #|    id: row.dataset.openDocument,
  #|    inOpenList: row.parentElement.classList.contains('sidebar-open-recent-list'),
  #|  }));
  #|  const oldViewport = viewport.getBoundingClientRect();
  #|  const oldShelf = shelf.getBoundingClientRect();
  #|  const previous = new Map(rows().map(entry => [entry.id, {
  #|    ...entry,
  #|    rect: entry.row.getBoundingClientRect(),
  #|  }]));
  #|  const oldHead = Array.from(previous.values()).find(entry => entry.inOpenList);
  #|  const animationId = 'quick-access-rows';
  #|  const timing = { id: animationId, duration: 210, easing: 'cubic-bezier(.32,.55,.42,1)' };
  #|  let observer, timeout;
  #|  const stop = () => {
  #|    observer?.disconnect();
  #|    clearTimeout(timeout);
  #|    if (shelf[pending] === stop) delete shelf[pending];
  #|  };
  #|  shelf[pending] = stop;
  #|
  #|  const play = (waitForNewRows) => {
  #|    if (shelf[pending] !== stop) return true;
  #|    if (!shelf.getClientRects().length || reduce.matches) {
  #|      stop();
  #|      return true;
  #|    }
  #|    const current = rows();
  #|    const visible = new Set(current.map(entry => entry.id));
  #|    if (waitForNewRows && ids.some(id => !previous.has(id) && !visible.has(id))) return false;
  #|    stop();
  #|
  #|    for (const { row } of current) {
  #|      for (const animation of row.getAnimations()) {
  #|        if (animation.id === animationId) animation.cancel();
  #|      }
  #|    }
  #|    const newHead = current.find(entry => entry.inOpenList);
  #|    const movedToTop = oldHead && newHead && oldHead.id !== newHead.id &&
  #|      previous.get(newHead.id)?.inOpenList &&
  #|      current.some(entry => entry.inOpenList && entry.id === oldHead.id);
  #|    const shelfTop = shelf.getBoundingClientRect().top;
  #|    const moves = current.map(entry => ({
  #|      ...entry,
  #|      old: previous.get(entry.id),
  #|      top: entry.row.getBoundingClientRect().top,
  #|    }));
  #|    for (const { row, id, old, top } of moves) {
  #|      if (!old || (movedToTop && id === newHead.id)) {
  #|        row.animate({ translate: ['0 -6px', '0 0'], opacity: [.45, 1] }, timing);
  #|      } else {
  #|        const delta = old.rect.top - oldShelf.top - (top - shelfTop);
  #|        if (Math.abs(delta) >= 1) row.animate({ translate: ['0 ' + delta + 'px', '0 0'] }, timing);
  #|      }
  #|    }
  #|
  #|    // Keep departures visible briefly without retaining an interactive row.
  #|    Object.assign(exits.style, {
  #|      top: (oldViewport.top - oldShelf.top) + 'px',
  #|      height: oldViewport.height + 'px',
  #|    });
  #|    for (const [id, old] of previous) {
  #|      if (visible.has(id) || old.rect.bottom <= oldViewport.top || old.rect.top >= oldViewport.bottom) continue;
  #|      const link = old.row.firstElementChild.cloneNode(true);
  #|      Object.assign(link.style, {
  #|        position: 'absolute', insetInline: 0, margin: 0,
  #|        top: (old.rect.top - oldViewport.top) + 'px',
  #|        height: old.rect.height + 'px',
  #|      });
  #|      exits.append(link);
  #|      const animation = link.animate({ opacity: [.55, 0] }, { ...timing, duration: 120 });
  #|      animation.finished.then(() => link.remove(), () => link.remove());
  #|    }
  #|    return true;
  #|  };
  #|  return () => {
  #|    if (play(true)) return;
  #|    // Rows outside the current tree may arrive with reader metadata.
  #|    observer = new MutationObserver(() => play(true));
  #|    observer.observe(viewport, { childList: true, subtree: true });
  #|    timeout = setTimeout(() => play(false), 1000);
  #|  };
  #|}

///|
extern "js" fn focus_open_document(id : String) -> Unit =
  #|(id) => {
  #|  if (document.activeElement !== document.body) return;
  #|  const rows = document.querySelector('.sidebar-open-documents');
  #|  const link = [...(rows?.querySelectorAll('.sidebar-open-link') ?? [])]
  #|    .find(link => link.getAttribute('href') === '/documents/' + id);
  #|  (link || document.querySelector('.sidebar-tree-heading > .nav-link'))?.focus({preventScroll: true});
  #|}

///|
fn merge_reader_metadata(current : Document, incoming : Document) -> Document {
  let latest = if current.title_revision > incoming.title_revision {
    current
  } else {
    incoming
  }
  {
    ..latest,
    updated_at: if current.updated_at > incoming.updated_at {
      current.updated_at
    } else {
      incoming.updated_at
    },
  }
}

///|
fn merge_workspace_metadata(
  result : LoadState[SpaceData],
  metadata : Map[String, Document],
) -> LoadState[SpaceData] {
  guard result is Ready(data) else { return result }
  Ready({
    ..data,
    documents: data.documents.map(doc => {
      metadata
      .get(encoded(doc.id))
      .map(cached => merge_reader_metadata(doc, cached))
      .unwrap_or(doc)
    }),
  })
}

///|
extern "js" fn read_open_document_limit(owner : String) -> Int32 =
  #|(owner) => {
  #|  try {
  #|    const limit = Number(localStorage.getItem('ourdocs.open-document-limit:' + owner));
  #|    if (Number.isInteger(limit) && limit >= 1 && limit <= 20) return limit;
  #|  } catch {}
  #|  return 5;
  #|}

///|
extern "js" fn save_open_document_limit(owner : String, limit : Int32) -> Unit =
  #|(owner, limit) => {
  #|  try { localStorage.setItem('ourdocs.open-document-limit:' + owner, String(limit)); } catch {}
  #|}
