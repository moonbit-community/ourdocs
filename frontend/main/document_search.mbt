///|
let search_dialog_id = "space-document-search"

///|
let search_trigger_id : String = search_dialog_id + "-trigger"

///|
#derive(Eq, FromJson, ToJson)
struct SearchFragment {
  text : String
  matched : Bool
}

///|
#derive(Eq, FromJson)
struct SearchHit {
  id : String
  title : String
  updated_at : String?
  title_match : Array[SearchFragment]
  blocks : Array[SearchBlockMatch]
  comment : SearchCommentMatch?
}

///|
#derive(Eq, FromJson)
struct SearchBlockMatch {
  block_id : String
  snippet : Array[SearchFragment]
}

///|
#derive(Eq, FromJson)
struct SearchCommentMatch {
  thread : String
  snippet : Array[SearchFragment]
}

///|
#derive(FromJson)
struct SearchResponse {
  results : Array[SearchHit]
}

///|
#derive(Eq)
struct SearchState {
  space : Space
  query : String
  request_id : String
  loading : Bool
  failed : Bool
  results : Array[SearchHit]
}

///|
enum SearchMsg {
  OpenSearch(Space)
  CloseSearch
  SearchInput(String)
  SearchReady(String)
  SearchLoaded(String, Response)
}

///|
extern "js" fn search_pause() -> @js.Promise[Unit] =
  #|() => new Promise(resolve => setTimeout(resolve, 180))

///|
extern "js" fn bind_search_keys() -> () -> Unit =
  #|() => {
  #|  const abort = new AbortController();
  #|  document.addEventListener('keydown', event => {
  #|    if (event.defaultPrevented || event.isComposing || event.keyCode === 229) return;
  #|    if ((event.metaKey || event.ctrlKey) && !event.shiftKey && !event.altKey && event.key.toLowerCase() === 'k') {
  #|      if (document.querySelector('dialog:modal')) return;
  #|      const trigger = document.getElementById('space-document-search-trigger');
  #|      if (trigger && trigger.getClientRects().length) {
  #|        event.preventDefault();
  #|        trigger.click();
  #|      }
  #|      return;
  #|    }
  #|    if (event.altKey || event.metaKey || event.ctrlKey || event.shiftKey) return;
  #|    const dialog = document.getElementById('space-document-search');
  #|    if (!dialog?.open || !dialog.contains(event.target)) return;
  #|    const field = dialog.querySelector('input');
  #|    const results = Array.from(dialog.querySelectorAll('[data-search-result]'))
  #|      .filter(result => result.getClientRects().length);
  #|    if (!results.length) return;
  #|    const index = results.indexOf(event.target);
  #|    if (event.key === 'Enter' && event.target === field) {
  #|      event.preventDefault();
  #|      (results.find(result => result.matches('[data-search-primary]')) || results[0]).click();
  #|    } else if (event.key === 'ArrowDown' && (event.target === field || index >= 0)) {
  #|      event.preventDefault();
  #|      results[Math.min(index + 1, results.length - 1)].focus();
  #|    } else if (event.key === 'ArrowUp' && index >= 0) {
  #|      event.preventDefault();
  #|      (results[index - 1] || field).focus();
  #|    }
  #|  }, { signal: abort.signal });
  #|  return () => abort.abort();
  #|}

///|
fn search_component(
  owner : String,
  expired : @rabbita.Cmd,
) -> (@rabbita.Val[SearchState?], @rabbita.Emit[SearchMsg]) {
  @rabbita.create_state_with_init(
    init=_ => (None, @rabbita.none),
    update=(state, message, emit) => {
      match message {
        OpenSearch(space) =>
          (
            Some({
              space,
              query: "",
              request_id: "",
              loading: false,
              failed: false,
              results: [],
            }),
            @modal.show(search_dialog_id, opener=search_trigger_id),
          )
        CloseSearch => (None, @rabbita.none)
        SearchInput(query) if state is Some(state) => {
          let loading = !query.trim().is_empty()
          let request_id = document_request_id()
          (
            Some({
              ..state,
              query,
              request_id,
              loading,
              failed: false,
              results: [],
            }),
            if loading {
              @rabbita.perform(_ => emit(SearchReady(request_id)), () => {
                search_pause().wait() catch {
                  _ => ()
                }
              })
            } else {
              @rabbita.none
            },
          )
        }
        SearchReady(id) if state is Some(state) && state.request_id == id =>
          (
            Some(state),
            request(
              "/api/spaces/" +
              encoded(state.space.id) +
              "/search?q=" +
              encoded(state.query),
              "GET",
              Json::null(),
              emit.map(response => SearchLoaded(id, response)),
              owner~,
            ),
          )
        SearchLoaded(id, response) if state is Some(state) &&
          state.request_id == id => {
          let parsed : SearchResponse? = if response.status == 200 {
            Some(@json.from_json(response.data)) catch {
              _ => None
            }
          } else {
            None
          }
          (
            Some({
              ..state,
              loading: false,
              failed: parsed is None,
              results: parsed.map(data => data.results).unwrap_or([]),
            }),
            if response.status == 401 {
              expired
            } else {
              @rabbita.none
            },
          )
        }
        _ => (state, @rabbita.none)
      }
    },
    subscriptions=(_, _) => {
      @sub.custom_sub(
        "document-search:" + owner,
        Local,
        SearchKeyBinding,
        @sub.SubLoader((_, _) => {
          let stop = bind_search_keys()
          Some({ unload: _ => stop(), update_tagger: _ => (), })
        }),
      )
    },
  )
}

///|
suberror SearchKeyBinding {
  SearchKeyBinding
}

///|
fn search_trigger(
  space : Space,
  language : String,
  emit : @rabbita.Emit[SearchMsg],
) -> @html.Html {
  let name = @i18n.text(language, "search.open")
  button(
    id=search_trigger_id,
    class="icon-button sidebar-search-trigger",
    type_="button",
    attrs=Attrs::build()
      .aria_label(name)
      .aria_haspopup("dialog")
      .aria_controls(search_dialog_id)
      .data_set("tooltip", name),
    on_click=emit(OpenSearch(space)),
    icon("search"),
  )
}

///|
fn search_highlights(fragments : Array[SearchFragment]) -> @html.Html {
  @html.fragment(
    fragments.map(fragment => {
      if fragment.matched {
        @html.mark(fragment.text)
      } else {
        text(fragment.text)
      }
    }),
  )
}

///|
fn search_result_link(
  path : String,
  fragment : String,
  class_ : String,
  primary : Bool,
  visit_fragment : @rabbita.Emit[
    (String, String, Array[SearchFragment], @rabbita.Cmd),
  ],
  content : Array[@html.Html],
  attrs~ : Attrs = Attrs::build(),
  matches~ : Array[SearchFragment] = [],
) -> @html.Html {
  let attrs = attrs.data_set("search-result", "")
  let attrs = if primary { attrs.data_set("search-primary", "") } else { attrs }
  a(
    class=class_ + " ui-focus-inset",
    href=if fragment.is_empty() { path } else { path + "#" + fragment },
    escape=!fragment.is_empty(),
    attrs=attrs.on_click(event => {
      if event.get_button() != 0 ||
        event.get_meta_key() ||
        event.get_ctrl_key() ||
        event.get_shift_key() ||
        event.get_alt_key() {
        return @rabbita.none
      }
      let close = @rabbita.batch([
        @modal.close(search_dialog_id),
        @modal.close("workspace-sidebar-navigation"),
      ])
      if fragment.is_empty() {
        close
      } else {
        event.prevent_default()
        visit_fragment((path, fragment, matches, close))
      }
    }),
    content,
  )
}

///|
fn search_result_group(
  hit : SearchHit,
  language : String,
  visit_fragment : @rabbita.Emit[
    (String, String, Array[SearchFragment], @rabbita.Cmd),
  ],
) -> @html.Html {
  let path = "/documents/" + encoded(hit.id)
  let title_matched = !hit.title_match.is_empty()
  let updated_id = "space-search-updated-" + encoded(hit.id)
  let title_attrs = if hit.updated_at is Some(_) {
    Attrs::build().aria_label(hit.title).aria_describedby(updated_id)
  } else {
    Attrs::build()
  }
  let title = search_result_link(
    path,
    "",
    "space-search-result",
    title_matched,
    visit_fragment,
    [
      span(class="file-icon", icon("document")),
      span(class="space-search-result-heading", [
        @html.strong(
          if title_matched {
            search_highlights(hit.title_match)
          } else {
            text(hit.title)
          },
        ),
        if hit.updated_at is Some(updated_at) {
          @html.time(
            id=updated_id,
            class="space-search-updated",
            attrs=Attrs::build().attribute("datetime", updated_at),
            @i18n.text(language, "search.updated", params={
              "date": local_datetime(
                updated_at,
                @i18n.locale(language).tag,
                "short",
              ),
            }),
          )
        } else {
          nothing
        },
      ]),
    ],
    attrs=title_attrs,
  )
  let blocks = hit.blocks.mapi((index, block) => {
    @html.li(
      search_result_link(
        path,
        "block-" + encoded(block.block_id),
        "space-search-excerpt",
        index == 0 && !title_matched,
        visit_fragment,
        [p(search_highlights(block.snippet))],
        matches=block.snippet,
      ),
    )
  })
  let visible = blocks.length().min(3)
  let comment = if hit.comment is Some(comment) {
    @html.li(
      search_result_link(
        path,
        "comment-" + encoded(comment.thread),
        "space-search-excerpt space-search-comment",
        blocks.is_empty() && !title_matched,
        visit_fragment,
        [
          span(class="space-search-comment-kind", [
            icon("comment"),
            span(
              class="space-search-comment-label",
              @i18n.text(language, "search.comment"),
            ),
          ]),
          p(search_highlights(comment.snippet)),
        ],
      ),
    )
  } else {
    nothing
  }
  @html.li(class="space-search-group", [
    title,
    if visible > 0 {
      @html.ul(class="space-search-excerpts", blocks[:visible].to_owned())
    } else {
      nothing
    },
    if blocks.length() > visible {
      @html.details(class="space-search-more", [
        @html.summary(
          class="ui-focus-inset",
          attrs=Attrs::build().data_set("search-result", ""),
          [
            icon("chevron-down"),
            span(
              @i18n.text(language, "search.blockCount", count=blocks.length()),
            ),
          ],
        ),
        @html.ul(blocks[visible:].to_owned()),
      ])
    } else {
      nothing
    },
    if hit.comment is Some(_) {
      @html.ul(class="space-search-excerpts", [comment])
    } else {
      nothing
    },
  ])
}

///|
fn search_dialog(
  state : SearchState?,
  language : String,
  emit : @rabbita.Emit[SearchMsg],
  visit_fragment : @rabbita.Emit[
    (String, String, Array[SearchFragment], @rabbita.Cmd),
  ],
) -> @html.Html {
  let title = @i18n.text(language, "search.open")
  @modal.view(
    search_dialog_id,
    class="space-search-dialog",
    attrs=Attrs::build().aria_label(title),
    on_close=emit(CloseSearch),
    light_dismiss=true,
    if state is Some(state) {
      let status = if state.query.trim().is_empty() {
        "search.hint"
      } else if state.loading {
        "search.loading"
      } else if state.failed {
        "search.failed"
      } else if state.results.is_empty() {
        "search.empty"
      } else {
        ""
      }
      [
        div(class="space-search-bar", [
          icon("search"),
          @text_field.view(
            state.query,
            emit.map(query => SearchInput(query)),
            size=@text_field.Compact,
            input_type=Search,
            placeholder=@i18n.text(language, "search.placeholder"),
            class_="space-search-input",
            autofocus=true,
            attrs=Attrs::build()
              .aria_label(title)
              .attribute("autocomplete", "off"),
            maxlength=160,
          ),
          button(
            class="icon-button",
            type_="button",
            attrs=Attrs::build().aria_label(
              @i18n.text(language, "search.close"),
            ),
            on_click=@modal.close(search_dialog_id),
            icon("close"),
          ),
        ]),
        div(class="space-search-scope", [icon("folder"), span(state.space.name)]),
        div(
          class="space-search-results",
          attrs=Attrs::build().aria_busy(state.loading.to_string()),
          [
            p(
              class="space-search-status",
              attrs=Attrs::build().role("status"),
              if status.is_empty() {
                ""
              } else {
                @i18n.text(language, status)
              },
            ),
            @html.ul(
              state.results.map(hit => {
                search_result_group(hit, language, visit_fragment)
              }),
            ),
          ],
        ),
      ]
    } else {
      []
    },
  )
}
