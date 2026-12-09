///|
#derive(ToJson)
pub(all) struct McpSearchHit {
  document_id : String
  title : String
  url : String
  updated_at : String
  matched_in : String
  block_id : String?
  snippet : String
  title_revision : Int32
  body_revision : Int32
}

///|
#derive(ToJson)
pub(all) struct McpSearchPage {
  results : Array[McpSearchHit]
  next_cursor : String?
  has_more : Bool
}

///|
#derive(ToJson)
pub(all) struct McpDocumentMetadata {
  document_id : String
  space_id : String
  title : String
  updated_at : String
  title_revision : Int32
}

///|
#derive(ToJson)
pub(all) struct McpDocumentPayload {
  document : McpDocumentMetadata
  markdown : String
  warnings : Array[@transfer.Warning]
  title_revision : Int32
  body_revision : Int32
}

///|
fn mcp_snippet(text : String, query : String) -> String {
  let offset = text.to_lower().find(query).unwrap_or(0).min(text.length())
  let start = (offset - 60).max(0)
  let end = (offset + query.length() + 120).min(text.length())
  let start = if start > 0 &&
    text[start].to_int() >= 0xDC00 &&
    text[start].to_int() <= 0xDFFF {
    start - 1
  } else {
    start
  }
  let end = if end < text.length() &&
    text[end].to_int() >= 0xDC00 &&
    text[end].to_int() <= 0xDFFF {
    end + 1
  } else {
    end
  }
  (if start > 0 { "…" } else { "" }) +
  text[start:end].to_owned() +
  (if end < text.length() { "…" } else { "" })
}

///|
pub fn Store::search_documents_for_mcp(
  self : Store,
  user : User,
  space_id : String,
  query : String,
  cursor : String?,
  limit : Int32,
) -> McpSearchPage raise {
  let query = query.trim().to_lower().to_owned()
  guard !query.is_empty() && query.length() <= 256 && limit >= 1 && limit <= 50 else {
    raise AccountError::Invalid("search")
  }
  guard self.space(user, space_id) is Some(_) else {
    raise AccountError::Missing
  }
  let documents = self.documents(user, space_id)
  let start = match cursor {
    None => 0
    Some(id) =>
      match documents.search_by(document => document.id == id) {
        Some(index) => index + 1
        None => raise AccountError::Invalid("cursor")
      }
  }
  let results : Array[McpSearchHit] = []
  let mut index = start
  let mut next_cursor : String? = None
  while index < documents.length() &&
        index - start < 64 &&
        results.length() < limit {
    let document = documents[index]
    index += 1
    next_cursor = Some(document.id)
    guard self.document_state(user, document.id) is Some(state) else {
      continue
    }
    if document.title.to_lower().contains(query) {
      results.push({
        document_id: document.id,
        title: document.title,
        url: "/documents/" + document.id,
        updated_at: document.updated_at,
        matched_in: "title",
        block_id: None,
        snippet: mcp_snippet(document.title, query),
        title_revision: document.title_revision,
        body_revision: state.revision,
      })
    } else {
      let bytes = @base64.decode(state.state) catch { _ => b"" }
      let session = match
        @collab.Session::join(client_id=fresh_client(), bytes) {
        Ok(session) => session
        Err(_) => continue
      }
      let hit = session.view().snapshot.document
        .leaves()
        .iter()
        .find_first(leaf => leaf.text.to_lower().contains(query))
      session.destroy()
      if hit is Some(leaf) {
        results.push({
          document_id: document.id,
          title: document.title,
          url: "/documents/" + document.id,
          updated_at: document.updated_at,
          matched_in: "body",
          block_id: Some(leaf.id),
          snippet: mcp_snippet(leaf.text, query),
          title_revision: document.title_revision,
          body_revision: state.revision,
        })
      }
    }
  }
  let has_more = index < documents.length()
  { results, next_cursor: if has_more { next_cursor } else { None }, has_more, }
}

///|
pub fn Store::read_document_for_mcp(
  self : Store,
  user : User,
  id : String,
) -> Json? raise {
  let (document, state) = self.export_snapshot(user, id) catch {
    TransferMissing => return None
    error => raise error
  }
  let bytes = @base64.decode(state.state) catch { _ => return None }
  let session = match @collab.Session::join(client_id=fresh_client(), bytes) {
    Ok(session) => session
    Err(_) => return None
  }
  defer session.destroy()
  let body = @transfer.export_markdown(session.view().snapshot.document, _ => {
    (None, "image")
  })
  Some(
    @json.to_json(McpDocumentPayload::{
      document: {
        document_id: document.id,
        space_id: document.space_id,
        title: document.title,
        updated_at: document.updated_at,
        title_revision: document.title_revision,
      },
      markdown: body.markdown,
      warnings: body.warnings,
      title_revision: document.title_revision,
      body_revision: state.revision,
    }),
  )
}

///|
pub fn Store::create_document_for_mcp(
  self : Store,
  user : User,
  space_id : String,
  folder_id : String?,
  title : String,
  markdown : String,
  request_id : String,
) -> (Document, Bool, Array[@transfer.Warning]) raise {
  guard attachment_hex(request_id, 32) else { raise @transfer.InvalidFile }
  guard markdown.length() <= @transfer.markdown_limit else {
    raise @transfer.TooLarge
  }
  let imported = @transfer.import_markdown(@utf8.encode(markdown)[:], _ => None)
  let input : Json = [
    Json(space_id),
    @json.to_json(folder_id),
    Json(title),
    Json(markdown),
  ]
  let fingerprint = token_hash(input.stringify())
  let (document, created) = self.publish_import(
    user,
    space_id,
    folder_id,
    title,
    request_id,
    fingerprint,
    imported.document,
    [],
    0L,
    0L,
  )
  (document, created, imported.warnings)
}

///|
pub fn Store::append_document_for_mcp(
  self : Store,
  user : User,
  id : String,
  markdown : String,
  expected_revision : Int32,
  request_id : String,
) -> (SaveResult, Array[@transfer.Warning]) raise {
  guard attachment_hex(request_id, 32) && !markdown.trim().is_empty() else {
    return (Invalid, [])
  }
  guard markdown.length() <= @transfer.markdown_limit else {
    return (TooLarge, [])
  }
  guard self.document_access(user, id) is Some({ can_edit: true, .. }) else {
    return (Missing, [])
  }
  let input : Json = [Json(id), Json(expected_revision), Json(markdown)]
  let fingerprint = token_hash(input.stringify())
  guard self.document_state(user, id) is Some(current) else {
    return (Missing, [])
  }
  match self.mcp_write_was_committed(user, id, request_id, fingerprint) {
    Some(true) => return (Saved(current), [])
    Some(false) => return (Invalid, [])
    None => ()
  }
  if current.revision != expected_revision {
    return (Conflict(current), [])
  }
  let existing = @base64.decode(current.state) catch {
    _ => return (Invalid, [])
  }
  let session = match
    @collab.Session::join(client_id=fresh_client(), existing) {
    Ok(session) => session
    Err(_) => return (Invalid, [])
  }
  defer session.destroy()
  let imported = @transfer.import_markdown(@utf8.encode(markdown)[:], _ => None)
  let blocks = imported.document.blocks
  guard !(blocks is [block] && block.is_empty_paragraph()) else {
    return (Invalid, imported.warnings)
  }
  session.dispatch(@core.EnsureTrailingParagraph)
  let before_paste = session.view().snapshot.document
  session.dispatch(
    @core.PasteFragment({
      version: 1,
      blocks,
      open_start: false,
      open_end: false,
    }),
  )
  if session.view().snapshot.document == before_paste {
    // A rejected paste leaves the placeholder untouched.
    return (Invalid, imported.warnings)
  }
  let result = self.save_document_state(
    user,
    id,
    @base64.encode(session.export_update()[:]),
    current.schema_version.max(session.required_schema()),
    expected_revision,
    mcp_request=Some((request_id, fingerprint)),
  )
  (result, imported.warnings)
}
