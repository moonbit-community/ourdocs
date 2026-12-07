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
  blur_pending : Bool
  draft_base : (String, Int32)?
}

///|
fn TitleModel::pending(self : TitleModel) -> Bool {
  self.busy ||
  self.uncertain ||
  self.draft.trim().to_owned() != self.document.title
}

///|
enum TitleMsg {
  EditTitle(Bool)
  TitleInput(String)
  BlurTitle
  EnterTitle
  TitleTick
  SaveTitle
  CancelTitle
  TitleResponse(Response, String)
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
  enter_body : () -> @rabbita.Cmd,
) -> (@rabbita.Val[@html.Html], @rabbita.Val[TitleModel], @rabbita.Cmd) {
  let key = "title:\{encoded(document.id)}"
  let mut draft_key = local_prefix("title", owner, document.id) +
    document_request_id()
  let last_value : Ref[String] = { val: "", }
  let owned_records : Map[String, String] = Map([])
  let resolved_titles : Set[String] = Set([])
  let selected_record : Ref[LocalRecord?] = { val: None, }
  let mut save_at = 0.0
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
        blur_pending: false,
        draft_base: initial.map(draft => (draft.base_title, draft.revision)),
      }
      if state.editing {
        set_unsaved(key, true)
      }
      (state, emit(CheckpointTitle))
    },
    update=(state, message, emit) => {
      let message = if message is SaveTitleForUpdate {
        if !state.pending() {
          return (state, @rabbita.none)
        }
        if state.error == "title.conflict" {
          return (state, @rabbita.none)
        }
        SaveTitle
      } else {
        message
      }
      if message is TitleTick &&
        (
          save_at == 0.0 ||
          clock_ms() < save_at ||
          state.busy ||
          state.composing ||
          !state.error.is_empty() ||
          !state.pending()
        ) {
        return (state, @rabbita.none)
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
        TitleComposition(composing) if state.editing =>
          ({ ..state, composing, }, @rabbita.none)
        FinalizedTitleComposition(draft) if state.editing => {
          if save_at == 0.0 {
            save_at = clock_ms() + 1000.0
          }
          (
            { ..state, composing: false, draft: single_line_title(draft), },
            if state.blur_pending {
              emit(BlurTitle)
            } else {
              @rabbita.none
            },
          )
        }
        RestoreTitle(index) if !state.busy &&
          index >= 0 &&
          index < choices.length() =>
          if restored(choices[index]) is Some(draft) {
            // Keep a different in-progress title as its own recovery candidate.
            draft_key = local_prefix("title", owner, document.id) +
              document_request_id()
            last_value.val = ""
            save_at = 0.0
            selected_record.val = Some(choices[index])
            (
              {
                ..state,
                draft: draft.draft,
                editing: true,
                draft_base: Some((draft.base_title, draft.revision)),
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
              @cmd.custom_cmd(
                _ => focus_title_input(false),
                kind=@cmd.after_render,
              ),
            )
          } else {
            ({ ..state, local_status: "error", }, @rabbita.none)
          }
        EditTitle(at_end) =>
          (
            { ..state, editing: true, },
            @cmd.custom_cmd(
              _ => focus_title_input(at_end),
              kind=@cmd.after_render,
            ),
          )
        TitleInput(draft) if state.editing => {
          if !state.composing && save_at == 0.0 {
            save_at = clock_ms() + 1000.0
          }
          (
            {
              ..state,
              draft: single_line_title(draft),
              error: if state.error == "title.conflict" {
                state.error
              } else {
                ""
              },
            },
            @rabbita.none,
          )
        }
        CancelTitle if !state.busy && !state.composing && state.uncertain =>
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
        CancelTitle if !state.busy && !state.composing => {
          save_at = 0.0
          (
            {
              ..state,
              draft: state.document.title,
              editing: false,
              error: "",
              blur_pending: false,
              draft_base: None,
            },
            @cmd.custom_cmd(_ => focus_title_heading(), kind=@cmd.after_render),
          )
        }
        BlurTitle if state.editing && state.composing =>
          ({ ..state, blur_pending: true, }, @rabbita.none)
        BlurTitle | EnterTitle if state.editing && !state.composing => {
          let title = state.draft.trim().to_owned()
          let valid = !title.is_empty() && title.length() <= 200
          let enter = message is EnterTitle
          let next = {
            ..state,
            editing: enter && !valid,
            blur_pending: false,
            error: if !valid && state.error.is_empty() {
              "title.invalid"
            } else {
              state.error
            },
          }
          if !next.editing && next.error.is_empty() && next.pending() {
            save_at = clock_ms()
          }
          (
            next,
            @rabbita.batch([
              if !next.editing && next.error.is_empty() {
                emit(TitleTick)
              } else {
                @rabbita.none
              },
              if enter && valid {
                enter_body()
              } else {
                @rabbita.none
              },
            ]),
          )
        }
        SaveTitle | TitleTick if !state.busy &&
          !state.composing &&
          local_user_id() == owner => {
          let title = state.draft.trim().to_owned()
          if title.is_empty() || title.length() > 200 {
            if message is SaveTitle {
              ({ ..state, error: "title.invalid", }, @rabbita.none)
            } else {
              (state, @rabbita.none)
            }
          } else if title == state.document.title && !state.uncertain {
            (
              {
                ..state,
                draft: title,
                editing: false,
                error: "",
                draft_base: None,
              },
              @rabbita.none,
            )
          } else {
            save_at = clock_ms() + 1000.0
            (
              {
                ..state,
                busy: true,
                uncertain: true,
                error: "",
                editing: state.editing && message is TitleTick,
              },
              request(
                "/api/documents/\{encoded(document.id)}/title",
                "PUT",
                {
                  "title": title,
                  "title_revision": state.document.title_revision,
                },
                emit.map(response => TitleResponse(response, state.draft)),
                owner~,
              ),
            )
          }
        }
        TitleResponse(response, submitted) =>
          if response.status == 200 || response.status == 409 {
            try {
              let document : Document = @json.from_json(response.data)
              if response.status == 200 {
                if state.draft.trim().to_owned() == document.title &&
                  !state.composing {
                  save_at = 0.0
                }
                (
                  {
                    ..state,
                    document,
                    draft: if !state.editing && state.draft == submitted {
                      document.title
                    } else {
                      state.draft
                    },
                    busy: false,
                    uncertain: false,
                    draft_base: None,
                  },
                  @rabbita.batch([changed(document), emit(TitleTick)]),
                )
              } else {
                (
                  {
                    ..state,
                    document,
                    busy: false,
                    uncertain: false,
                    error: "title.conflict",
                    draft_base: Some(
                      state.draft_base.unwrap_or(
                        (state.document.title, state.document.title_revision),
                      ),
                    ),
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
                  blur_pending: false,
                  draft_base: None,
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
      let pending = next.pending()
      let mut next = next
      let mut storage_command = @rabbita.none
      if pending && !next.composing {
        let (base_title, revision) = next.draft_base.unwrap_or(
          (next.document.title, next.document.title_revision),
        )
        let draft : TitleDraft = {
          version: 1,
          draft: next.draft,
          base_title,
          revision,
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
            resolved_titles.insert(draft.draft)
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
      set_unsaved(key, pending || next.composing)
      (next, @rabbita.batch([storage_command, command]))
    },
    subscriptions=(_, emit) => {
      @sub.batch([
        @sub.every(100, emit(TitleTick)),
        @sub.custom_sub(
          key,
          Local,
          TitleGuard(key, emit),
          @sub.SubLoader(load_title_guard),
        ),
      ])
    },
  )
  let view = state.view2(language, (state, language) => {
    let recovery = div(class="local-title-recovery", [
      if state.local_status == "ready" ||
        state.local_status == "saving" ||
        state.local_status == "saved" {
        span(
          hidden=true,
          attrs=Attrs::build().data_set(
            "title-local-status",
            state.local_status,
          ),
          nothing,
        )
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
    div(
      class="document-title-region",
      attrs=Attrs::build().data_set(
        "title-composing",
        if state.composing {
          "true"
        } else {
          "false"
        },
      ),
      [
        if state.editing {
          div([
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
                on_input=emit.map(value => TitleInput(value)),
                attrs=Attrs::build()
                  .aria_invalid(
                    if state.error == "title.invalid" {
                      "true"
                    } else {
                      "false"
                    },
                  )
                  .aria_describedby(
                    if state.error == "title.invalid" {
                      "document-title-error"
                    } else {
                      ""
                    },
                  )
                  .attribute("enterkeyhint", "next")
                  .on_blur(event => {
                    if event
                      .related_target()
                      .bind(target => target.to_element())
                      .bind(element => {
                        element.closest(
                          ".local-title-recovery, .document-title-actions",
                        )
                      })
                      is Some(_) {
                      @rabbita.none
                    } else {
                      emit(BlurTitle)
                    }
                  })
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
                    if state.composing || event.is_composing() || ime_key(event) {
                      return @rabbita.none
                    }
                    if event.key() == "Escape" {
                      event.prevent_default()
                      emit(CancelTitle)
                    } else if event.key() == "Enter" {
                      event.prevent_default()
                      if event.repeat() {
                        @rabbita.none
                      } else {
                        emit(EnterTitle)
                      }
                    } else {
                      @rabbita.none
                    }
                  }),
                nothing,
              ),
            ]),
          ])
        } else {
          let display_title = if state.error.is_empty() &&
            !state.draft.trim().is_empty() {
            state.draft.trim().to_owned()
          } else {
            state.document.title
          }
          h1(
            class="document-title-heading",
            attrs=Attrs::build().aria_label(display_title),
            button(
              class="document-title-button",
              on_click=emit(EditTitle(false)),
              attrs=Attrs::build().aria_label(
                @i18n.text(language, "title.edit", params={
                  "title": display_title,
                }),
              ),
              display_title,
            ),
          )
        },
        recovery,
        if state.error.is_empty() {
          nothing
        } else {
          div([
            p(
              class="document-title-error",
              attrs=Attrs::build().id("document-title-error").role("alert"),
              @i18n.text(language, state.error, params={
                "title": state.document.title,
              }),
            ),
            div(class="document-title-actions", [
              if state.error == "title.invalid" {
                nothing
              } else {
                button(
                  type_="button",
                  class="text-button",
                  disabled=state.busy || state.composing,
                  on_click=emit(SaveTitle),
                  @i18n.text(
                    language,
                    if state.error == "title.conflict" {
                      "title.overwrite"
                    } else {
                      "save.retry"
                    },
                  ),
                )
              },
              button(
                type_="button",
                class="text-button",
                disabled=state.busy || state.composing,
                on_click=emit(CancelTitle),
                @i18n.text(
                  language,
                  if state.error == "title.conflict" {
                    "title.useLatest"
                  } else {
                    "title.discard"
                  },
                ),
              ),
            ]),
          ])
        },
      ],
    )
  })
  (view, state, emit(EditTitle(true)))
}

///|
extern "js" fn ime_key(event : @dom.KeyboardEvent) -> Bool =
  #|(event) => event.keyCode === 229

///|
fn single_line_title(value : String) -> String {
  value.replace_all(old="\r", new="").replace_all(old="\n", new="")
}
