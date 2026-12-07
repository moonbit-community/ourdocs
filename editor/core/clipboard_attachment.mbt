///|
fn clipboard_attachment_scope(document : String) -> String {
  let digest = @crypto.bytes_to_hex_string(
    @crypto.sha256(@utf8.encode("ourdocs:clipboard-image:" + document)),
  )
  "att-" + digest[:16].to_owned()
}

///|
/// Use the ordinary image ID format so existing readers can display the block.
/// The reservation derives the same ID from the authenticated writer and nonce.
pub fn clipboard_attachment_id(
  document : String,
  writer : String,
  nonce : String,
) -> String {
  let digest = @crypto.bytes_to_hex_string(
    @crypto.sha256(
      @utf8.encode(document + "\u0000" + writer + "\u0000" + nonce),
    ),
  )
  clipboard_attachment_scope(document) + digest[:16].to_owned()
}

///|
/// A same-document clipboard block can be saved before its bytes are reserved.
/// This check grants no attachment access.
pub fn is_clipboard_attachment_id(document : String, id : String) -> Bool {
  id.length() == 36 &&
  id.has_prefix(clipboard_attachment_scope(document)) &&
  id[20:].iter().all(ch => ch.is_ascii_digit() || (ch >= 'a' && ch <= 'f'))
}
