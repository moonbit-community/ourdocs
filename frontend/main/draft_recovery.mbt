///|
#derive(Eq, @json.FromJson, @json.ToJson)
struct BodyDraft {
  version : Int32
  state : String
}

///|
#derive(@json.FromJson, @json.ToJson)
priv struct BodyDraftUpdates {
  version : Int32
  updates : Array[String]
}

///|
fn body_updates_value(updates : Array[Bytes]) -> String {
  let record : BodyDraftUpdates = {
    version: 2,
    updates: updates.map(bytes => @base64.encode(bytes[:])),
  }
  @json.ToJson::to_json(record).stringify()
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
  fragment : @rabbita.Val[(String, Int32, Array[SearchFragment])],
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
  let incremental : Array[(LocalRecord, Bytes)] = []
  for record in records {
    let valid = try {
      let raw = @json.parse(record.value)
      if raw is { "version": Number(2.0, ..), .. } {
        let draft : BodyDraftUpdates = @json.from_json(raw)
        let mut size = 0
        let packets = []
        for update in draft.updates {
          size += update.length()
          guard size <= 2796204 else { fail("Oversized draft update") }
          packets.push(@base64.decode(update))
        }
        guard !packets.is_empty() &&
          @collab.merge_updates(packets) is Ok(update) else {
          fail("Invalid draft update")
        }
        incremental.push((record, update))
        continue
      }
      let draft : BodyDraft = @json.from_json(raw)
      guard draft.version == 1 && draft.state.length() <= 2796204 else {
        fail("Unsupported draft")
      }
      let bytes = @base64.decode(draft.state)
      guard @collab.Session::join(client_id=client_id(), bytes) is Ok(checked) else {
        fail("Invalid draft")
      }
      defer checked.destroy()
      guard !checked.has_pending_updates() else { fail("Incomplete draft") }
      session.receive(bytes) is Ok(_)
    } catch {
      _ => false
    }
    if valid {
      restored.push(record)
    } else {
      failed = true
    }
  }
  if !incremental.is_empty() {
    let updates = incremental.map(entry => entry.1)
    if replay_body_updates(session, updates) {
      restored.append(incremental.map(entry => entry.0))
    } else {
      // An incomplete writer must not leave missing dependencies in the open
      // editor. Restore independent writers where possible and keep failed rows.
      let writers : Map[String, Array[(LocalRecord, Bytes)]] = Map([])
      for entry in incremental {
        let key = entry.0.key
        let writer = key
          .rev_find(":")
          .map(index => key[:index].to_owned())
          .unwrap_or(key)
        writers.get_or_init(writer, () => []).push(entry)
      }
      let mut waiting = writers.values().to_array()
      while !waiting.is_empty() {
        let remaining = waiting.filter(entries => {
          if replay_body_updates(session, entries.map(entry => entry.1)) {
            restored.append(entries.map(entry => entry.0))
            false
          } else {
            true
          }
        })
        if remaining.length() == waiting.length() {
          failed = true
          break
        }
        waiting = remaining
      }
    }
  }
  (restored, failed)
}

///|
fn replay_body_updates(
  session : @collab.Session,
  updates : Array[Bytes],
) -> Bool {
  guard @collab.merge_updates(updates) is Ok(merged) &&
    @collab.Session::join(client_id=client_id(), session.export_update())
    is Ok(checked) else {
    return false
  }
  defer checked.destroy()
  checked.receive(merged) is Ok(_) &&
  !checked.has_pending_updates() &&
  session.receive(merged) is Ok(_)
}
