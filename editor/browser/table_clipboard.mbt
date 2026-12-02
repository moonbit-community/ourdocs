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
/// Native events and toolbar actions use one synchronous fragment codec.
fn grid_clipboard_request(
  session : @collab.Session,
  raw : String,
  clipboard_image : (String) -> ClipboardImageRequest?,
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
    decode_clipboard_fragment(request.internal, request.html) is Some(fragment) else {
    return empty.to_json().stringify()
  }
  let fragment = safe_clipboard_fragment(fragment, view.snapshot.document)
  guard table.accepts_fragment(rows, columns, fragment) else {
    return empty.to_json().stringify()
  }
  session.dispatch(PasteTableCells(request.table, rows, columns, fragment))
  { ..empty, accepted: true, }.to_json().stringify()
}
