///|
/// Display names are independent of persisted parser identifiers.
fn code_language_name(id : String, plain_text : String) -> String {
  match id {
    "text" => plain_text
    "moonbit" => "MoonBit"
    "javascript" => "JavaScript"
    "typescript" => "TypeScript"
    "json" => "JSON"
    "python" => "Python"
    "bash" => "Bash"
    _ => id
  }
}
