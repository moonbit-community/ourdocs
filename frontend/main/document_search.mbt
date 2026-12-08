///|
let search_dialog_id = "space-document-search"

///|
let search_trigger_id : String = search_dialog_id + "-trigger"

///|
#derive(Eq, FromJson)
struct SearchFragment {
  text : String
  matched : Bool
}

///|
#derive(Eq, FromJson)
struct SearchHit {
  id : String
  title : String
  title_match : Array[SearchFragment]
  snippet : Array[SearchFragment]
  comment_thread : String?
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
  #|    const results = Array.from(dialog.querySelectorAll('[data-search-result]'));
  #|    if (!results.length) return;
  #|    const index = results.indexOf(event.target);
  #|    if (event.key === 'Enter' && event.target === field) {
  #|      event.preventDefault();
  #|      results[0].click();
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
fn search_dialog(
  state : SearchState?,
  language : String,
  emit : @rabbita.Emit[SearchMsg],
  visit_fragment : @rabbita.Emit[(String, String, @rabbita.Cmd)],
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
          input(
            class="ui-compact-field",
            input_type=Search,
            value=state.query,
            placeholder=@i18n.text(language, "search.placeholder"),
            on_input=emit.map(query => SearchInput(query)),
            attrs=Attrs::build()
              .aria_label(title)
              .autofocus(true)
              .attribute("maxlength", "160")
              .attribute("autocomplete", "off"),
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
                let path = "/documents/" + encoded(hit.id)
                let fragment = hit.comment_thread.map(thread => {
                  "comment-" + encoded(thread)
                })
                @html.li(
                  a(
                    class="space-search-result ui-focus-inset",
                    href=path + fragment.map(value => "#" + value).unwrap_or(""),
                    escape=fragment is Some(_),
                    attrs=Attrs::build()
                      .data_set("search-result", "")
                      .on_click(event => {
                        if event.get_meta_key() ||
                          event.get_ctrl_key() ||
                          event.get_shift_key() ||
                          event.get_alt_key() {
                          return @rabbita.none
                        }
                        let close = @rabbita.batch([
                          @modal.close(search_dialog_id),
                          @modal.close("workspace-sidebar-navigation"),
                        ])
                        match fragment {
                          Some(fragment) => {
                            event.prevent_default()
                            visit_fragment((path, fragment, close))
                          }
                          None => close
                        }
                      }),
                    [
                      span(
                        class="file-icon",
                        icon(
                          if hit.comment_thread is Some(_) {
                            "comment"
                          } else {
                            "document"
                          },
                        ),
                      ),
                      div([
                        @html.strong(
                          if hit.title_match.is_empty() {
                            text(hit.title)
                          } else {
                            search_highlights(hit.title_match)
                          },
                        ),
                        if hit.snippet.is_empty() {
                          nothing
                        } else {
                          p(search_highlights(hit.snippet))
                        },
                      ]),
                    ],
                  ),
                )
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
