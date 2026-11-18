///|
#derive(Eq)
struct TitleModel {
  document : Document
  draft : String
  editing : Bool
  busy : Bool
  uncertain : Bool
  error : String
  local_status : String
  composing : Bool
}

///|
enum TitleMsg {
  EditTitle
  TitleInput(String)
  SaveTitle
  CancelTitle
  TitleResponse(Response)
  ReconciledTitle(Response)
  CheckpointTitle
  SaveTitleForUpdate
  LocalTitleSaved(String, Bool)
  TitleComposition(Bool)
  FinalizedTitleComposition(String)
  RestoreTitle(Int32)
}

///|
suberror TitleGuard {
  TitleGuard(String, @rabbita.Emit[TitleMsg])
}

///|
fn load_title_guard(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  guard payload is TitleGuard(key, emit) else { return None }
  let mut tagger = emit
  let listener = listen_update_save(() => {
    scheduler.add(tagger(SaveTitleForUpdate))
  })
  Some({
    unload: _ => {
      stop_update_save(listener)
      remove_unsaved(key)
    },
    update_tagger: payload => {
      if payload is TitleGuard(_, updated) {
        tagger = updated
      }
    },
  })
}

///|
fn document_title_component(
  document : Document,
  language : @rabbita.Val[String],
  changed : @rabbita.Emit[Document],
  owner : String,
  records : Array[LocalRecord],
  storage_failed : Bool,
) -> (@rabbita.Val[@html.Html], @rabbita.Val[TitleModel]) {
  let key = "title:\{document.id}"
  let mut draft_key = local_prefix("title", owner, document.id) +
    document_request_id()
  let last_value : Ref[String] = { val: "", }
  let owned_records : Map[String, String] = Map([])
  let resolved_titles : Set[String] = Set([])
  let selected_record : Ref[LocalRecord?] = { val: None, }
  fn restored(record : LocalRecord) -> TitleDraft? {
    try {
      let draft : TitleDraft = @json.from_json(@json.parse(record.value))
      if draft.version == 1 &&
        draft.draft.length() <= 200 &&
        draft.revision >= 1 &&
        draft.base_title.length() <= 200 {
        Some(draft)
      } else {
        None
      }
    } catch {
      _ => None
    }
  }
  let candidate = records
    .iter()
    .find_first(record => restored(record) is Some(_))
  selected_record.val = candidate
  let recovery_failed = storage_failed ||
    records.any(record => restored(record) is None)
  let choices : Array[LocalRecord] = []
  for record in records {
    if restored(record) is Some(draft) &&
      !choices.any(previous => {
        restored(previous).map(draft => draft.draft) == Some(draft.draft)
      }) {
      choices.push(record)
    }
  }
  let initial = match candidate {
    Some(record) => restored(record)
    None => None
  }
  let (state, emit) = @rabbita.create_state_with_init(
    init=emit => {
      let state : TitleModel = {
        document,
        draft: initial.map(draft => draft.draft).unwrap_or(document.title),
        editing: initial is Some(_),
        busy: false,
        uncertain: initial
        .map(draft => {
          draft.uncertain ||
          records.any(record => {
            restored(record) is Some(other) &&
            other.draft == draft.draft &&
            other.uncertain
          })
        })
        .unwrap_or(false),
        error: if initial is Some(draft) &&
          draft.revision != document.title_revision &&
          draft.draft != document.title {
          "title.conflict"
        } else {
          ""
        },
        local_status: if recovery_failed {
          "error"
        } else if initial is Some(_) {
          "restored"
        } else {
          "ready"
        },
        composing: false,
      }
      if state.editing {
        set_unsaved(key, true)
      }
      (state, emit(CheckpointTitle))
    },
    update=(state, message, emit) => {
      let message = if message is SaveTitleForUpdate {
        if !state.editing && !state.uncertain {
          return (state, @rabbita.none)
        }
        if state.error == "title.conflict" {
          return (state, @rabbita.none)
        }
        SaveTitle
      } else {
        message
      }
      let (next, command) = match message {
        CheckpointTitle => (state, @rabbita.none)
        LocalTitleSaved(value, ok) =>
          if value == last_value.val {
            (
              {
                ..state,
                local_status: if ok && !recovery_failed {
                  "saved"
                } else {
                  "error"
                },
              },
              @rabbita.none,
            )
          } else {
            (state, @rabbita.none)
          }
        TitleComposition(composing) => ({ ..state, composing, }, @rabbita.none)
        FinalizedTitleComposition(draft) =>
          (
            { ..state, composing: false, draft: single_line_title(draft), },
            @rabbita.none,
          )
        RestoreTitle(index) if !state.busy &&
          index >= 0 &&
          index < choices.length() =>
          if restored(choices[index]) is Some(draft) {
            // Keep a different in-progress title as its own recovery candidate.
            draft_key = local_prefix("title", owner, document.id) +
              document_request_id()
            last_value.val = ""
            selected_record.val = Some(choices[index])
            (
              {
                ..state,
                draft: draft.draft,
                editing: true,
                uncertain: draft.uncertain ||
                records.any(record => {
                  restored(record) is Some(other) &&
                  other.draft == draft.draft &&
                  other.uncertain
                }),
                error: if draft.revision != state.document.title_revision &&
                  draft.draft != state.document.title {
                  "title.conflict"
                } else {
                  ""
                },
                local_status: "restored",
              },
              @cmd.custom_cmd(_ => focus_title_input(), kind=@cmd.after_render),
            )
          } else {
            ({ ..state, local_status: "error", }, @rabbita.none)
          }
        EditTitle =>
          (
            { ..state, editing: true, error: "", },
            @cmd.custom_cmd(_ => focus_title_input(), kind=@cmd.after_render),
          )
        TitleInput(draft) if !state.busy =>
          (
            { ..state, draft: single_line_title(draft), error: "", },
            @rabbita.none,
          )
        CancelTitle if !state.busy && state.uncertain =>
          (
            { ..state, busy: true, error: "", },
            request(
              "/api/documents/\{encoded(document.id)}",
              "GET",
              Json::null(),
              emit.map(response => ReconciledTitle(response)),
              owner~,
            ),
          )
        CancelTitle if !state.busy =>
          (
            { ..state, draft: state.document.title, editing: false, error: "", },
            @cmd.custom_cmd(_ => focus_title_heading(), kind=@cmd.after_render),
          )
        SaveTitle if !state.busy && !state.composing && local_user_id() == owner => {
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
                owner~,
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
                    local_status: "ready",
                    composing: false,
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
                  local_status: "ready",
                  composing: false,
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
      let pending = next.editing &&
        (next.draft != next.document.title || next.uncertain)
      let mut next = next
      let mut storage_command = @rabbita.none
      if pending && !next.composing {
        let draft : TitleDraft = {
          version: 1,
          draft: next.draft,
          base_title: next.document.title,
          revision: next.document.title_revision,
          uncertain: next.uncertain,
        }
        let value = @json.ToJson::to_json(draft).stringify()
        if value != last_value.val ||
          (next.local_status == "error" && message is CheckpointTitle) {
          last_value.val = value
          owned_records[draft_key] = value
          next = { ..next, local_status: "saving", }
          let target_key = draft_key
          storage_command = @cmd.custom_cmd(scheduler => {
            local_write("put", target_key, value, ok => {
              scheduler.add(emit(LocalTitleSaved(value, ok)))
            })
          })
        }
      } else if !next.composing && !next.uncertain {
        if !last_value.val.is_empty() {
          local_write("compare-remove", draft_key, last_value.val, _ => ())
        }
        if selected_record.val is Some(record) {
          let chosen = restored(record)
          if chosen is Some(draft) {
            resolved_titles.add(draft.draft)
          }
          let related = records.copy()
          for key, value in owned_records {
            related.push({ key, value, })
          }
          for previous in related {
            if restored(previous).map(draft => draft.draft) ==
              chosen.map(draft => draft.draft) {
              local_write("compare-remove", previous.key, previous.value, _ => {
                ()
              })
            }
          }
          selected_record.val = None
        }
        last_value.val = ""
        next = {
          ..next,
          local_status: if recovery_failed {
            "error"
          } else {
            "ready"
          },
        }
      }
      set_unsaved(
        key,
        next.busy ||
        next.uncertain ||
        (next.editing && next.draft != next.document.title),
      )
      (next, @rabbita.batch([storage_command, command]))
    },
    subscriptions=(_, emit) => {
      @sub.custom_sub(
        key,
        Local,
        TitleGuard(key, emit),
        @sub.SubLoader(load_title_guard),
      )
    },
  )
  let view = state.view2(language, (state, language) => {
    let recovery = div(class="local-title-recovery", [
      if state.local_status == "ready" {
        nothing
      } else {
        p(
          class="local-draft-status",
          attrs=Attrs::build()
            .role("status")
            .data_set("title-local-status", state.local_status),
          @i18n.text(language, "local." + state.local_status),
        )
      },
      if state.local_status == "error" {
        button(
          class="text-button",
          type_="button",
          on_click=emit(CheckpointTitle),
          @i18n.text(language, "local.retry"),
        )
      } else {
        nothing
      },
      if choices.length() > 1 {
        div(
          class="title-draft-choices",
          [
            for index, record in choices => {
              if restored(record) is Some(draft) &&
                resolved_titles.contains(draft.draft) {
                nothing
              } else {
                button(
                  class="text-button",
                  type_="button",
                  disabled=state.busy || restored(record) is None,
                  on_click=emit(RestoreTitle(index)),
                  @i18n.text(language, "local.titleChoice", params={
                    "title": restored(record)
                    .map(draft => draft.draft)
                    .unwrap_or(""),
                  }),
                )
              }
            }
          ],
        )
      } else {
        nothing
      },
    ])
    if state.editing {
      form(
        class="document-title-form",
        attrs=Attrs::build().data_set(
          "title-composing",
          if state.composing {
            "true"
          } else {
            "false"
          },
        ),
        on_submit=emit(SaveTitle),
        [
          label(
            class="sr-only",
            for_="document-title-input",
            @i18n.text(language, "title.label"),
          ),
          div(class="document-title-field", [
            span(
              class="document-title-measure",
              attrs=Attrs::build().aria_hidden("true"),
              if state.draft.is_empty() {
                "\u{200b}"
              } else {
                state.draft
              },
            ),
            @html.textarea(
              id="document-title-input",
              class="document-title-input",
              value=state.draft,
              maxlength=200,
              rows=1,
              read_only=state.busy,
              on_input=emit.map(value => TitleInput(value)),
              attrs=Attrs::build()
                .aria_invalid(
                  if state.error.is_empty() {
                    "false"
                  } else {
                    "true"
                  },
                )
                .on_compositionstart(_ => emit(TitleComposition(true)))
                .on_compositionend(_ => {
                  @cmd.custom_cmd(scheduler => {
                    // Some engines send the committed input after compositionend.
                    after_transaction(() => {
                      scheduler.add(
                        emit(FinalizedTitleComposition(title_input_value())),
                      )
                    })
                  })
                })
                .on_keydown(event => {
                  if event.key() == "Enter" && event.is_composing() {
                    event.prevent_default()
                    return @rabbita.none
                  }
                  if event.key() == "Escape" && !event.is_composing() {
                    event.prevent_default()
                    emit(CancelTitle)
                  } else if event.key() == "Enter" {
                    event.prevent_default()
                    emit(SaveTitle)
                  } else {
                    @rabbita.none
                  }
                }),
              nothing,
            ),
          ]),
          recovery,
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
        ],
      )
    } else {
      div(class="document-title-region", [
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
        ),
        recovery,
      ])
    }
  })
  (view, state)
}

///|
fn single_line_title(value : String) -> String {
  value.replace_all(old="\r", new="").replace_all(old="\n", new="")
}
