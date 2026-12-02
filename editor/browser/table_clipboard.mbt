///|
#derive(FromJson)
priv struct GridClipboardRequest {
  kind : String
  table : String
  selection : @core.GridSelection
  internal : String
  html : String
}

///|
/// Native events and toolbar actions use the same grid validation.
fn grid_clipboard_request(
  session : @collab.Session,
  raw : String,
  clipboard_image : (String) -> ClipboardImageRequest?,
  files : Array[ImageFile],
  rich_images : Bool,
  paste : (String, Array[String], Array[String], ClipboardContent) -> Bool,
) -> String {
  let empty = empty_clipboard_reply
  let request : GridClipboardRequest = @json.from_json(@json.parse(raw)) catch {
    _ => return empty.to_json().stringify()
  }
  let view = session.view()
  guard !view.composing &&
    !view.read_only &&
    view.snapshot.document.table(request.table) is Some(table) else {
    return empty.to_json().stringify()
  }
  let (rows, columns) = table.selection_cells(request.selection)
  if request.kind == "copy" {
    return table
      .fragment(request.table, rows, columns)
      .map(fragment => encode_clipboard_fragment(fragment, clipboard_image~))
      .unwrap_or(empty.to_json().stringify())
  }
  guard request.kind == "paste" &&
    decode_clipboard_content(request.internal, request.html, files, rich_images)
    is Some(content) else {
    return empty.to_json().stringify()
  }
  guard table.accepts_fragment(rows, columns, content.fragment) &&
    paste(request.table, rows, columns, content) else {
    return empty.to_json().stringify()
  }
  { ..empty, accepted: true, }.to_json().stringify()
}
