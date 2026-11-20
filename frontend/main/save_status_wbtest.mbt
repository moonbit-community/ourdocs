///|
fn status_title() -> TitleModel {
  {
    document: {
      id: "test",
      space_id: "space",
      title: "Title",
      summary: "",
      author: "Writer",
      author_id: Some("writer"),
      updated_at: "",
      title_revision: 1,
    },
    draft: "Title",
    editing: false,
    busy: false,
    uncertain: false,
    error: "",
    local_status: "ready",
    composing: false,
    blur_pending: false,
    draft_base: None,
  }
}

///|
fn status_live() -> LiveView {
  {
    connection: "connected",
    dirty: false,
    editing: false,
    busy: false,
    error: "",
    revision: 1,
    updated_at: "",
    members: [],
    contributors: { version: 0, people: [], },
    local_status: "ready",
  }
}

///|
test "a single save status prioritizes connection and pending acknowledgments" {
  let live = status_live()
  let title = status_title()
  assert_eq(document_save_status(live, false, title).kind, "saved")
  assert_eq(
    document_save_status({ ..live, connection: "connecting", }, false, title).kind,
    "connecting",
  )
  assert_eq(
    document_save_status({ ..live, busy: true, dirty: true, }, false, title).kind,
    "saving",
  )
  assert_eq(
    document_save_status({ ..live, dirty: true, }, false, title).kind,
    "unsaved",
  )
  assert_eq(
    document_save_status(
      { ..live, busy: true, dirty: true, editing: true, },
      false,
      title,
    ).kind,
    "editing",
  )
  assert_eq(
    document_save_status(
      { ..live, connection: "offline", dirty: true, local_status: "saved", },
      false,
      title,
    ).label,
    "save.offlineLocal",
  )
  assert_eq(
    document_save_status({ ..live, error: "save.access", }, false, title).kind,
    "error",
  )
}

///|
test "unsaved titles and composition never report all changes saved" {
  let live = status_live()
  let title = status_title()
  let dirty = { ..title, editing: true, draft: "Draft", }
  assert_eq(document_save_status(live, false, dirty).kind, "unsaved")
  assert_eq(
    document_save_status(live, false, { ..dirty, editing: false, }).kind,
    "unsaved",
  )
  assert_eq(
    document_save_status(live, false, { ..dirty, busy: true, }).kind,
    "saving",
  )
  assert_eq(
    document_save_status(live, false, { ..dirty, error: "title.conflict", }).label,
    "save.titleAttention",
  )
  assert_eq(document_save_status(live, true, title).kind, "editing")
  assert_eq(
    document_save_status(live, false, { ..title, composing: true, }).kind,
    "unsaved",
  )
}
