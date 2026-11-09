///|
#derive(Eq)
struct TitleModel {
  document : Document
  draft : String
  editing : Bool
  busy : Bool
  uncertain : Bool
  error : String
}

///|
enum TitleMsg {
  EditTitle
  TitleInput(String)
  SaveTitle
  CancelTitle
  TitleResponse(Response)
  ReconciledTitle(Response)
}

///|
suberror TitleGuard {
  TitleGuard(String)
}

///|
fn load_title_guard(payload : Error, _ : &@cmd.Scheduler) -> @sub.RunningSub? {
  guard payload is TitleGuard(key) else { return None }
  Some({ unload: _ => remove_unsaved(key), update_tagger: _ => (), })
}

///|
fn document_title_component(
  document : Document,
  language : @rabbita.Val[String],
  changed : @rabbita.Emit[Document],
) -> @rabbita.Val[@html.Html] {
  let key = "title:\{document.id}"
  let (state, emit) = @rabbita.create_state_with_init(
    init=_ => {
      (
        {
          document,
          draft: document.title,
          editing: false,
          busy: false,
          uncertain: false,
          error: "",
        },
        @rabbita.none,
      )
    },
    update=(state, message, emit) => {
      let (next, command) = match message {
        EditTitle =>
          (
            { ..state, editing: true, error: "", },
            @cmd.custom_cmd(_ => focus_title_input(), kind=@cmd.after_render),
          )
        TitleInput(draft) if !state.busy =>
          ({ ..state, draft, error: "", }, @rabbita.none)
        CancelTitle if !state.busy && state.uncertain =>
          (
            { ..state, busy: true, error: "", },
            request(
              "/api/documents/\{encoded(document.id)}",
              "GET",
              Json::null(),
              emit.map(response => ReconciledTitle(response)),
            ),
          )
        CancelTitle if !state.busy =>
          (
            { ..state, draft: state.document.title, editing: false, error: "", },
            @cmd.custom_cmd(_ => focus_title_heading(), kind=@cmd.after_render),
          )
        SaveTitle if !state.busy => {
          let title = state.draft.trim().to_owned()
          if title.is_empty() || title.length() > 200 {
            ({ ..state, error: "title.invalid", }, @rabbita.none)
          } else if title == state.document.title && !state.uncertain {
            (
              { ..state, draft: title, editing: false, error: "", },
              @cmd.custom_cmd(
                _ => focus_title_heading(),
                kind=@cmd.after_render,
              ),
            )
          } else {
            (
              { ..state, busy: true, uncertain: true, error: "", },
              request(
                "/api/documents/\{encoded(document.id)}/title",
                "PUT",
                {
                  "title": title,
                  "title_revision": state.document.title_revision,
                },
                emit.map(response => TitleResponse(response)),
              ),
            )
          }
        }
        TitleResponse(response) =>
          if response.status == 200 || response.status == 409 {
            try {
              let document : Document = @json.from_json(response.data)
              if response.status == 200 {
                (
                  {
                    document,
                    draft: document.title,
                    editing: false,
                    busy: false,
                    uncertain: false,
                    error: "",
                  },
                  @rabbita.batch([
                    changed(document),
                    @cmd.custom_cmd(
                      _ => focus_title_heading(),
                      kind=@cmd.after_render,
                    ),
                  ]),
                )
              } else {
                (
                  {
                    ..state,
                    document,
                    busy: false,
                    uncertain: false,
                    error: "title.conflict",
                  },
                  changed(document),
                )
              }
            } catch {
              _ =>
                (
                  { ..state, busy: false, error: "title.failed", },
                  @rabbita.none,
                )
            }
          } else {
            (
              {
                ..state,
                busy: false,
                error: if response.status == 401 {
                  "title.session"
                } else if response.status == 404 {
                  "title.access"
                } else if response.status == 400 {
                  "title.invalid"
                } else {
                  "title.failed"
                },
              },
              @rabbita.none,
            )
          }
        ReconciledTitle(response) =>
          if response.status == 200 {
            try {
              let data : DocumentData = @json.from_json(response.data)
              let document = data.document
              (
                {
                  document,
                  draft: document.title,
                  editing: false,
                  busy: false,
                  uncertain: false,
                  error: "",
                },
                @rabbita.batch([
                  changed(document),
                  @cmd.custom_cmd(
                    _ => focus_title_heading(),
                    kind=@cmd.after_render,
                  ),
                ]),
              )
            } catch {
              _ =>
                (
                  { ..state, busy: false, error: "title.failed", },
                  @rabbita.none,
                )
            }
          } else {
            (
              {
                ..state,
                busy: false,
                error: if response.status == 401 {
                  "title.session"
                } else if response.status == 404 {
                  "title.access"
                } else {
                  "title.failed"
                },
              },
              @rabbita.none,
            )
          }
        _ => (state, @rabbita.none)
      }
      set_unsaved(
        key,
        next.busy ||
        next.uncertain ||
        (next.editing && next.draft != next.document.title),
      )
      (next, command)
    },
    subscriptions=(_, _) => {
      @sub.custom_sub(
        key,
        Local,
        TitleGuard(key),
        @sub.SubLoader(load_title_guard),
      )
    },
  )
  state.view2(language, (state, language) => {
    if state.editing {
      form(class="document-title-form", on_submit=emit(SaveTitle), [
        label(
          class="sr-only",
          for_="document-title-input",
          @i18n.text(language, "title.label"),
        ),
        input(
          id="document-title-input",
          class="document-title-input",
          value=state.draft,
          maxlength=200,
          read_only=state.busy,
          on_input=emit.map(value => TitleInput(value)),
          attrs=Attrs::build()
            .aria_invalid(if state.error.is_empty() { "false" } else { "true" })
            .on_keydown(event => {
              if event.key() == "Enter" && event.is_composing() {
                event.prevent_default()
                return @rabbita.none
              }
              if event.key() == "Escape" && !event.is_composing() {
                event.prevent_default()
                emit(CancelTitle)
              } else {
                @rabbita.none
              }
            }),
        ),
        div(class="document-title-actions", [
          button(
            type_="submit",
            class="text-button",
            disabled=state.busy,
            @i18n.text(
              language,
              if state.busy {
                "title.saving"
              } else if state.error == "title.conflict" {
                "title.overwrite"
              } else {
                "title.save"
              },
            ),
          ),
          button(
            type_="button",
            class="text-button title-cancel",
            disabled=state.busy,
            on_click=emit(CancelTitle),
            @i18n.text(
              language,
              if state.error == "title.conflict" {
                "title.useLatest"
              } else {
                "title.cancel"
              },
            ),
          ),
        ]),
        if state.error.is_empty() {
          nothing
        } else {
          p(
            class="document-title-error",
            attrs=Attrs::build().role("alert"),
            @i18n.text(language, state.error, params={
              "title": state.document.title,
            }),
          )
        },
      ])
    } else {
      h1(
        class="document-title-heading",
        attrs=Attrs::build().aria_label(state.document.title),
        button(
          class="document-title-button",
          on_click=emit(EditTitle),
          attrs=Attrs::build().aria_label(
            @i18n.text(language, "title.edit", params={
              "title": state.document.title,
            }),
          ),
          state.document.title,
        ),
      )
    }
  })
}
