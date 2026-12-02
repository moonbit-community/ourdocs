///|
#derive(Eq, @json.FromJson, @json.ToJson)
struct BodyDraft {
  version : Int32
  state : String
}

///|
#derive(Eq, @json.FromJson, @json.ToJson)
struct TitleDraft {
  version : Int32
  draft : String
  base_title : String
  revision : Int32
  uncertain : Bool
}

///|
#derive(Eq)
struct DraftBundle {
  bodies : Array[LocalRecord]
  titles : Array[LocalRecord]
  failed : Bool
}

///|
async fn read_drafts(owner : String, id : String) -> DraftBundle noraise {
  try {
    let bodies : LocalResult = @json.from_json(
      @json.parse(
        local_transaction("list", local_prefix("body", owner, id), "").wait(),
      ),
    )
    let titles : LocalResult = @json.from_json(
      @json.parse(
        local_transaction("list", local_prefix("title", owner, id), "").wait(),
      ),
    )
    {
      bodies: bodies.records,
      titles: titles.records,
      failed: !bodies.ok || !titles.ok,
    }
  } catch {
    _ => { bodies: [], titles: [], failed: true, }
  }
}

///|
/// Load recovery records before mounting either the editor or its network owner.
fn document_editor_component(
  data : DocumentData,
  language : @rabbita.Val[String],
  on_saved : @rabbita.Emit[(String, String)],
  metadata_changed : @rabbita.Emit[Document],
  active : @rabbita.Val[Bool],
  focus_new : Ref[String?],
  owner : String,
  access_lost : @rabbita.Cmd,
  fragment : @rabbita.Val[(String, Int32)],
  expired : @rabbita.Cmd,
  export_emit : @rabbita.Emit[ExportMsg],
  panel_memory : DocumentPanelMemory,
) -> @rabbita.Val[WorkspacePage] {
  if !data.can_edit() {
    return mounted_document_editor(
      data,
      language,
      on_saved,
      metadata_changed,
      active,
      focus_new,
      owner,
      { bodies: [], titles: [], failed: false, },
      access_lost,
      fragment,
      expired,
      export_emit,
      panel_memory,
    )
  }
  let (records, _) = @rabbita.create_state_with_init(
    init=emit => {
      (
        None,
        @rabbita.perform(bundle => emit(bundle), () => {
          read_drafts(owner, data.document.id)
        }),
      )
    },
    update=(_, bundle : DraftBundle, _) => (Some(bundle), @rabbita.none),
  )
  records.switch_by(
    records => {
      match records {
        None =>
          language.map(language => {
            workspace_page(
              loading_view(language, false),
              document_panel_available=true,
            )
          })
        Some(records) =>
          mounted_document_editor(
            data, language, on_saved, metadata_changed, active, focus_new, owner,
            records, access_lost, fragment, expired, export_emit, panel_memory,
          )
      }
    },
    by=records => if records is Some(_) { "ready" } else { "pending" },
  )
}

///|
fn restore_body(
  session : @collab.Session,
  records : Array[LocalRecord],
) -> (Array[LocalRecord], Bool) {
  let restored = []
  let mut failed = false
  for record in records {
    let valid = try {
      let draft : BodyDraft = @json.from_json(@json.parse(record.value))
      guard draft.version == 1 && draft.state.length() <= 2796204 else {
        fail("Unsupported draft")
      }
      let bytes = @base64.decode(draft.state)
      let checked = @collab.Session::join(client_id=client_id(), bytes).unwrap()
      defer checked.destroy()
      guard !checked.has_pending_updates() else { fail("Incomplete draft") }
      session.receive(bytes).unwrap()
      true
    } catch {
      _ => false
    }
    if valid {
      restored.push(record)
    } else {
      failed = true
    }
  }
  (restored, failed)
}
