///|
#derive(Eq)
priv struct MentionQuery {
  block : String
  offset : Int32
  start : Int32
  end : Int32
  text : String
  insert_space : Bool
}

///|
fn mention_query(view : @collab.View) -> MentionQuery? {
  let { document, selection, .. } = view.snapshot
  if view.read_only || view.composing || selection.anchor != selection.focus {
    return None
  }
  let point = selection.focus
  guard document.leaves().iter().find_first(leaf => leaf.id == point.block)
    is Some(leaf) &&
    !leaf.kind.is_atomic() &&
    !leaf.kind.is_code() else {
    return None
  }
  let prefix = leaf.text[:point.offset]
  guard prefix.rev_find("@") is Some(offset) else { return None }
  if offset > 0 {
    let before = prefix.unsafe_get(offset - 1).to_int()
    if (before >= 97 && before <= 122) ||
      (before >= 65 && before <= 90) ||
      (before >= 48 && before <= 57) ||
      [64, 95, 43, 46, 45].contains(before) {
      return None
    }
  }
  let text = prefix[offset + 1:]
  if text.length() > 80 ||
    text.contains_any(
      chars="\t\n\r\u2028\u2029/\\,;:!?()[]{}，。！？、；：）】」『』",
    ) ||
    text.has_prefix(" ") ||
    text.contains("  ") {
    return None
  }
  let mut position = 0
  for run in @core.project_mentions(leaf.runs) {
    let end = position + run.text.length()
    if position <= offset &&
      offset < end &&
      run.marks.any(mark => mark is Mention(_)) {
      return None
    }
    position = end
  }
  Some({
    block: point.block,
    offset,
    start: leaf.start + offset,
    end: leaf.start + point.offset,
    text: text.trim().to_owned(),
    insert_space: point.offset == leaf.text.length() ||
    !" \t\u2028\u3000".contains(leaf.text[point.offset:point.offset + 1]),
  })
}

///|
#derive(Eq, FromJson)
priv struct MentionPerson {
  id : String
  name : String
  handle : String
}

///|
#derive(Eq)
priv struct MentionPicker {
  query : MentionQuery?
  target : @editor_ui.InlineTarget?
  search : String
  dismissed : (String, Int32)?
  people : Array[MentionPerson]
  active : Int32
  keyboard_navigation : Int32
  pending : Bool
  failed : Bool
}

///|
priv enum MentionMsg {
  CheckMention
  OpenMention(@editor_ui.InlineTarget)
  UpdateMentionSearch(String)
  SearchMention(MentionQuery)
  MentionResults(MentionQuery, Response)
  MentionKey(String)
  ChooseMention(Int32)
  HoverMention(Int32)
}

///|
suberror MentionPickerBinding {
  MentionPickerBinding(String, @rabbita.Emit[MentionMsg])
}

///|
extern "js" fn mount_mention_picker(
  id : String,
  sync_popup_sheet : (@modal.PopupSheetElement, String, Bool) -> Unit,
  handle : (String) -> Unit,
) -> (Bool) -> Unit =
  #|(id, syncPopupSheet, handle) => {
  #| const abort = new AbortController(), options = {signal:abort.signal,capture:true};
  #| const owner = () => document.getElementById(id);
  #| const panel = () => document.getElementById(`${id}-mention-picker`);
  #| const compact = matchMedia('(max-width: 600px)');
  #| const search = () => panel()?.querySelector('[data-mention-search]');
  #| const focused = () => (owner()===document.activeElement || panel()?.contains(document.activeElement)) && document.hasFocus();
  #| let frame=0, enabled=false, revealedNavigation='0';
  #| let observedPanel;
  #| const schedule=()=>{cancelAnimationFrame(frame);frame=requestAnimationFrame(place);};
  #| const navigationChanges=new MutationObserver(schedule);
  #| const clear = () => {
  #|   const editor=owner(); if (!editor?.hasAttribute('data-mention-suggestions')) return;
  #|   for (const name of ['aria-controls','aria-activedescendant','aria-haspopup','data-mention-suggestions']) editor.removeAttribute(name);
  #| };
  #| const place = () => {
  #|   const popup=panel();
  #|   if(popup!==observedPanel){
  #|     navigationChanges.disconnect();
  #|     if(popup)navigationChanges.observe(popup,{attributeFilter:['data-keyboard-navigation']});
  #|     observedPanel=popup;
  #|   }
  #|   if (!popup || !focused()) {
  #|     if (popup) { syncPopupSheet(popup, 'editor', false); popup.removeAttribute('popover'); popup.removeAttribute('data-positioned'); }
  #|     revealedNavigation='0';
  #|     clear();
  #|     return;
  #|   }
  #|   const list=popup.querySelector('[role=listbox]');
  #|   const sheet = compact.matches && !owner()?.closest('.comment-composer');
  #|   syncPopupSheet(popup, 'editor', sheet);
  #|   if (sheet) {
  #|     for (const property of ['left', 'top', '--mention-picker-space']) popup.style.removeProperty(property);
  #|   } else {
  #|     const modal = owner()?.closest('dialog:modal');
  #|     if (modal && typeof popup.showPopover === 'function' && !popup.matches(':popover-open')) {
  #|       popup.setAttribute('popover', 'manual');
  #|       popup.showPopover();
  #|     } else if (!modal) popup.removeAttribute('popover');
  #|     const bounds=document[Symbol.for('ourdocs.blocks.input.v1')]?.geometry(id);
  #|     const viewport=window.visualViewport;
  #|     const left=viewport?.offsetLeft||0, top=viewport?.offsetTop||0;
  #|     const right=left+(viewport?.width||window.innerWidth), bottom=top+(viewport?.height||window.innerHeight);
  #|     if(!bounds||bounds.bottom<top||bounds.top>bottom){popup.removeAttribute('data-positioned');clear();return;}
  #|     const below=Math.max(0,bottom-bounds.bottom-14), above=Math.max(0,bounds.top-top-14);
  #|     const maxHeight=parseFloat(getComputedStyle(popup).getPropertyValue('--mention-picker-max-height'));
  #|     const contentHeight=popup.offsetHeight+popup.scrollHeight-popup.clientHeight;
  #|     const hiddenOptions=list ? list.scrollHeight-list.clientHeight : 0;
  #|     const flip=below<Math.min(maxHeight,contentHeight+hiddenOptions)&&above>below;
  #|     popup.style.setProperty('--mention-picker-space',`${flip?above:below}px`);
  #|     popup.style.left=`${Math.max(left+8,Math.min(bounds.left,right-popup.offsetWidth-8))}px`;
  #|     popup.style.top=`${flip?Math.max(top+8,bounds.top-popup.offsetHeight-6):bounds.bottom+6}px`;
  #|   }
  #|   popup.dataset.positioned='true';
  #|   const field=search();
  #|   if(field&&!field.dataset.initialFocus){field.dataset.initialFocus='';field.focus({preventScroll:true});}
  #|   const editor=field||owner();
  #|   const active=list?.querySelector('[aria-selected=true]');
  #|   const navigation=popup.dataset.keyboardNavigation;
  #|   const reveal=navigation!=='0'&&navigation!==revealedNavigation;
  #|   revealedNavigation=navigation;
  #|   if(!list){if(field){field.removeAttribute('aria-controls');field.removeAttribute('aria-activedescendant');}clear();return;}
  #|   if(!field)editor.dataset.mentionSuggestions='';
  #|   editor.setAttribute('aria-controls',list.id);
  #|   editor.setAttribute('aria-haspopup','listbox');
  #|   if(active){
  #|     editor.setAttribute('aria-activedescendant',active.id);
  #|     if(reveal){
  #|       const row=active.getBoundingClientRect(), box=list.getBoundingClientRect();
  #|       if(row.top<box.top)list.scrollTop-=box.top-row.top;
  #|       else if(row.bottom>box.bottom)list.scrollTop+=row.bottom-box.bottom;
  #|     }
  #|   }else editor.removeAttribute('aria-activedescendant');
  #| };
  #| window.addEventListener('keydown',event=>{
  #|   const popup=panel();
  #|   if(!popup?.hasAttribute('data-positioned')||!focused()||document[Symbol.for('ourdocs.blocks.input.v1')]?.composing||event.isComposing||event.keyCode===229||event.altKey||event.ctrlKey||event.metaKey||event.shiftKey)return;
  #|   if(event.key==='Escape'||(['ArrowDown','ArrowUp','Enter'].includes(event.key)&&popup.querySelector('[role=option]'))){
  #|     event.preventDefault();event.stopImmediatePropagation();handle(event.key);
  #|   }
  #| },options);
  #| window.addEventListener('pointerdown',event=>{
  #|   const popup = panel();
  #|   if (popup?.contains(event.target)) {
  #|     if (event.target === popup && popup.hasAttribute('data-editor-sheet')) {
  #|       const { left, top, right, bottom } = popup.getBoundingClientRect();
  #|       if (event.clientX < left || event.clientX > right || event.clientY < top || event.clientY > bottom) handle('outside');
  #|     }
  #|     return;
  #|   }
  #|   if(popup && (search() || !owner()?.contains(event.target)))handle('outside');
  #| },options);
  #| document.addEventListener('focusin',event=>{
  #|   if(owner()===event.target){if(enabled)handle('context');schedule();}
  #|   else if(panel()&&!panel().contains(event.target)){clear();handle('outside');}
  #| },options);
  #| document.addEventListener('ourdocs-editor-view',event=>{if(event.detail===id){handle('context');schedule();}},options);
  #| window.addEventListener('scroll',event=>{if(!panel()?.contains(event.target))schedule();},options);
  #| window.addEventListener('resize',schedule,options);
  #| window.visualViewport?.addEventListener('resize',schedule,options);
  #| window.visualViewport?.addEventListener('scroll',schedule,options);
  #| window.addEventListener('blur',event=>{if(event.target===window&&panel())handle('outside');},options);
  #| return live=>{enabled=live;if(live)schedule();else{clear();abort.abort();navigationChanges.disconnect();cancelAnimationFrame(frame);}};
  #| }

///|
extern "js" fn mention_editor_focused(id : String) -> Bool =
  #|id=>document.getElementById(id)===document.activeElement&&document.hasFocus()

///|
fn load_mention_picker(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  guard payload is MentionPickerBinding(id, emit) else { return None }
  let mut emit = emit
  let mount = mount_mention_picker(id, @modal.sync_popup_sheet, key => {
    scheduler.add(
      if key == "context" {
        emit(CheckMention)
      } else {
        emit(MentionKey(key))
      },
    )
  })
  mount(true)
  Some({
    unload: _ => mount(false),
    update_tagger: payload => {
      if payload is MentionPickerBinding(_, updated) {
        emit = updated
        mount(true)
      }
    },
  })
}

///|
fn mention_picker(
  editor_id : String,
  editor_state : @rabbita.Val[@collab.View],
  read : () -> @core.Snapshot,
  group : @rabbita.Emit[Array[@core.Command]],
  focus : @rabbita.Cmd,
  resolve_target : (@editor_ui.InlineTarget) -> (Int32, Int32)?,
  document : String,
  owner : String,
  language : @rabbita.Val[String],
  expired : @rabbita.Cmd,
  comment_limit? : Int32,
) -> (@rabbita.Val[@html.Html], @rabbita.Emit[@editor_ui.InlineTarget]) {
  let typed = editor_state.map(mention_query)
  let (state, emit) = @rabbita.create_state_with_input(
    input=typed,
    init=(emit, _) => {
      (
        {
          query: None,
          target: None,
          search: "",
          dismissed: None,
          people: [],
          active: 0,
          keyboard_navigation: 0,
          pending: false,
          failed: false,
        },
        emit(CheckMention),
      )
    },
    update=(state : MentionPicker, typed_query, msg, emit) => {
      let search = match msg {
        UpdateMentionSearch(search) => search
        _ => state.search
      }
      let current = match state.target {
        None => typed_query
        Some(target) =>
          resolve_target(target).map(range => {
            let (start, end) = range
            let doc = read().document
            let point = doc.point_at(end)
            let leaf = doc
              .leaves()
              .iter()
              .find_first(leaf => leaf.id == point.block)
              .unwrap()
            {
              block: point.block,
              offset: doc.point_at(start).offset,
              start,
              end,
              text: search.trim().to_owned(),
              insert_space: point.offset == leaf.text.length() ||
              !" \t\u2028\u3000".contains(
                leaf.text[point.offset:point.offset + 1],
              ),
            }
          })
      }
      match msg {
        OpenMention(target) =>
          (
            {
              ..state,
              target: Some(target),
              search: "",
              query: None,
              dismissed: None,
            },
            emit(CheckMention),
          )
        UpdateMentionSearch(_) | CheckMention => {
          let key = current.map(query => (query.block, query.offset))
          let dismissed = if key == state.dismissed {
            state.dismissed
          } else {
            None
          }
          let query = if state.target is Some(_) {
            current
          } else if dismissed is Some(_) || !mention_editor_focused(editor_id) {
            None
          } else {
            current
          }
          if query == state.query &&
            dismissed == state.dismissed &&
            !(state.target is Some(_) && query is None) {
            return ({ ..state, search, }, @rabbita.none)
          }
          let command = match query {
            Some(query) =>
              @rabbita.delay(
                emit(SearchMention(query)),
                if query.text.is_empty() {
                  0
                } else {
                  140
                },
              )
            None => @rabbita.none
          }
          (
            {
              query,
              search,
              target: if query is None {
                None
              } else {
                state.target
              },
              dismissed,
              people: [],
              active: 0,
              keyboard_navigation: state.keyboard_navigation,
              pending: query is Some(_),
              failed: false,
            },
            command,
          )
        }
        SearchMention(query) if state.query == Some(query) &&
          current == Some(query) =>
          (
            state,
            request(
              "/api/documents/\{encoded(document)}/mention-candidates?q=\{encoded(query.text)}" +
              (if comment_limit is Some(_) { "&scope=comment" } else { "" }),
              "GET",
              Json::null(),
              emit.map(response => MentionResults(query, response)),
              owner~,
            ),
          )
        MentionResults(query, response) if state.query == Some(query) &&
          current == Some(query) => {
          if response.status == 401 {
            return ({ ..state, query: None, target: None, }, expired)
          }
          let people : Array[MentionPerson]? = if response.status == 200 {
            Some(@json.from_json(response.data)) catch {
              _ => None
            }
          } else {
            None
          }
          (
            {
              ..state,
              people: people.unwrap_or([]),
              pending: false,
              failed: people is None,
            },
            @rabbita.none,
          )
        }
        MentionKey("Escape" | "outside") =>
          (
            {
              ..state,
              query: None,
              target: None,
              dismissed: current.map(query => (query.block, query.offset)),
            },
            if msg is MentionKey("Escape") && state.target is Some(_) {
              focus
            } else {
              @rabbita.none
            },
          )
        MentionKey("ArrowDown" | "ArrowUp") if !state.people.is_empty() => {
          let count = state.people.length()
          let step = if msg is MentionKey("ArrowDown") { 1 } else { count - 1 }
          (
            {
              ..state,
              active: (state.active + step) % count,
              keyboard_navigation: state.keyboard_navigation + 1,
            },
            @rabbita.none,
          )
        }
        HoverMention(active) if state.people.get(active) is Some(_) =>
          ({ ..state, active, }, @rabbita.none)
        MentionKey("Enter") => (state, emit(ChooseMention(state.active)))
        ChooseMention(index) => {
          guard current is Some(query) &&
            state.query == current &&
            state.people.get(index) is Some(person) else {
            return (state, @rabbita.none)
          }
          let mention : @core.Mention = {
            id: document_request_id(),
            user_id: person.id,
            name: if comment_limit is Some(_) {
              person.handle
            } else {
              person.name
            },
          }
          if !mention.valid() {
            return (state, @rabbita.none)
          }
          let size = read().document.plain_text().length() -
            (query.end - query.start) +
            1 +
            mention.name.length()
          if comment_limit is Some(limit) && size > limit {
            return (state, @rabbita.none)
          }
          let commands : Array[@core.Command] = [
            if state.target is Some(_) {
              InsertInline(
                query.start,
                query.end,
                "@" + mention.name,
                Mention(mention),
              )
            } else {
              InsertMention(query.start, query.end, mention)
            },
          ]
          if query.insert_space &&
            (comment_limit is None || size < comment_limit.unwrap()) {
            commands.push(Insert(" "))
          }
          (
            {
              ..state,
              query: None,
              target: None,
              dismissed: Some((query.block, query.offset)),
            },
            @rabbita.batch([group(commands), focus]),
          )
        }
        _ => (state, @rabbita.none)
      }
    },
    subscriptions=(_, _, emit) => {
      @sub.custom_sub(
        "mention-picker:\{editor_id}",
        Local,
        MentionPickerBinding(editor_id, emit),
        @sub.SubLoader(load_mention_picker),
      )
    },
  )
  let view = state.view2(language, (state, language) => {
    if state.query is None {
      return nothing
    }
    let id = editor_id + "-mention-picker"
    let label = @i18n.text(language, "mention.people")
    @overlay.panel(
      class_="mention-picker",
      attrs=Attrs::build()
        .id(id)
        .data_set("keyboard-navigation", state.keyboard_navigation.to_string()),
      children=[
        div(class="mention-picker-label", label),
        if state.target is Some(_) {
          @text_field.view(
            state.search,
            emit.map(search => UpdateMentionSearch(search)),
            size=@text_field.Compact,
            maxlength=80,
            placeholder=@i18n.text(language, "mention.searchPeople"),
            class_="mention-picker-search",
            attrs=Attrs::build()
              .data_set("mention-search", "")
              .aria_label(@i18n.text(language, "mention.searchPeople"))
              .role("combobox")
              .aria_autocomplete("list")
              .aria_expanded((!state.people.is_empty()).to_string()),
          )
        } else {
          nothing
        },
        if state.people.is_empty() {
          p(
            class="mention-picker-feedback",
            attrs=Attrs::build().role("status"),
            @i18n.text(
              language,
              if state.pending {
                "mention.searching"
              } else if state.failed {
                "mention.failed"
              } else {
                "mention.empty"
              },
            ),
          )
        } else {
          div(
            id=id + "-list",
            class="mention-options",
            attrs=Attrs::build()
              .role("listbox")
              .aria_label(label)
              .tabindex(-1)
              .on_mousedown(event => {
                event.prevent_default()
                @rabbita.none
              }),
            state.people.mapi((index, person) => {
              div(
                id=id + "-option-" + index.to_string(),
                class="mention-option",
                attrs=Attrs::build()
                  .role("option")
                  .aria_selected((state.active == index).to_string())
                  .on_mouseenter(_ => emit(HoverMention(index))),
                on_click=emit(ChooseMention(index)),
                [
                  presence_avatar({
                    id: person.id,
                    name: person.name,
                    color: None,
                    windows: 1,
                  }),
                  div(class="mention-person", [
                    span(class="mention-person-name", person.name),
                    span(class="mention-person-handle", "@" + person.handle),
                  ]),
                  if person.id == owner {
                    span(
                      class="mention-self",
                      @i18n.text(language, "mention.you"),
                    )
                  } else {
                    nothing
                  },
                ],
              )
            }),
          )
        },
      ],
    )
  })
  (view, emit.map(target => OpenMention(target)))
}
