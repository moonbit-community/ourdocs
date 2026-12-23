///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct AttachmentAttributes {
  attachment_id : String
  filename : String
  size : Int32
}

///|
pub fn AttachmentAttributes::valid(self : AttachmentAttributes) -> Bool {
  self.attachment_id.length() == 36 &&
  self.attachment_id.has_prefix("att-") &&
  self.attachment_id[4:]
  .iter()
  .all(ch => ch.is_ascii_digit() || (ch >= 'a' && ch <= 'f')) &&
  self.size > 0 &&
  self.size <= 104857600 &&
  !self.filename.is_empty() &&
  self.filename.length() <= 255 &&
  self.filename
  .iter()
  .all(ch => ch.to_int() >= 32 && ch.to_int() != 127 && ch != '/' && ch != '\\')
}

///|
pub fn attachment_extension(filename : String) -> String {
  let name = filename.to_lower()
  guard name.rev_find(".") is Some(dot) && dot > 0 else { return "" }
  name[dot + 1:].to_owned()
}

///|
pub fn office_attachment_kind(filename : String) -> String? {
  match attachment_extension(filename) {
    "xls" | "xlsx" => Some("spreadsheet")
    "doc" | "docx" => Some("document")
    "ppt" | "pptx" => Some("presentation")
    _ => None
  }
}
