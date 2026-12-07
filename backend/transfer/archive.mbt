///|
pub let markdown_limit : Int32 = 512 * 1024

///|
pub let archive_limit : Int32 = 32 * 1024 * 1024

///|
pub let entry_limit : Int32 = 64

///|
pub(all) struct ImportPackage {
  name : String
  markdown : BytesView
  files : Map[String, BytesView]
}

///|
fn safe_path(path : String) -> Bool {
  !path.is_empty() &&
  path.length() <= 1024 &&
  !path.contains("\\") &&
  !path.contains(":") &&
  !path.iter().any(ch => ch < ' ' || ch == '\u007f') &&
  path.split("/").all(part => !part.is_empty() && part != "." && part != "..")
}

///|
pub fn link_filename(path : String) -> String {
  let path = decode_component(path).unwrap_or(path)
  let filename = path
    .split("/")
    .last()
    .map(part => part.to_owned())
    .unwrap_or("")
  sanitize_name(filename, 180)
}

///|
pub fn sanitize_name(name : String, limit : Int32) -> String {
  let output = StringBuilder()
  let mut length = 0
  for ch in name {
    let character = if ch < ' ' ||
      (ch >= '\u007f' && ch <= '\u009f') ||
      ch == '\u2028' ||
      ch == '\u2029' ||
      "/\\:*?\"<>|".contains(ch.to_string()) {
      '_'
    } else {
      ch
    }
    let code = character.to_int()
    length += if code < 0x80 {
      1
    } else if code < 0x800 {
      2
    } else if code < 0x10000 {
      3
    } else {
      4
    }
    if length > limit {
      break
    }
    output.write_char(character)
  }
  output.to_string().trim(chars=" .").to_owned()
}

///|
pub fn filename_stem(name : String) -> String {
  let name = name.split("/").last().map(part => part.to_owned()).unwrap_or("")
  let lower = name.to_lower()
  let suffix = if lower.has_suffix(".markdown") { 9 } else { 3 }
  sanitize_name(name[:(name.length() - suffix).max(0)].to_owned(), 160)
}

///|
fn is_markdown(path : String) -> Bool {
  let lower = path.to_lower()
  lower.has_suffix(".md") || lower.has_suffix(".markdown")
}

///|
pub fn read_package(
  name : String,
  content : BytesView,
) -> ImportPackage raise TransferError {
  if is_markdown(name) {
    guard content.length() <= markdown_limit else { raise TooLarge }
    return { name, markdown: content, files: Map([]), }
  }
  guard name.to_lower().has_suffix(".zip") else { raise InvalidFile }
  guard content.length() <= archive_limit else { raise TooLarge }
  let archive = @zip.read_all(
    content,
    limits=@zip.ReadLimits(
      max_package_bytes=archive_limit,
      max_entries=entry_limit,
      max_entry_uncompressed_bytes=archive_limit,
      max_total_uncompressed_bytes=archive_limit,
    ),
  ) catch {
    @zip.ZipError(LimitExceeded(..), _) => raise TooLarge
    _ => raise InvalidArchive
  }
  let files = Map([])
  let seen = Set([])
  let mut markdown = None
  for entry in archive.entries() {
    let name = entry.name()
    let directory = name.has_suffix("/")
    let key = if directory { name[:name.length() - 1].to_owned() } else { name }
    let file_type = (entry.external_attributes() >> 16) & 0xf000U
    guard safe_path(key) &&
      !seen.contains(key) &&
      (
        entry.creator_system() != 3 ||
        file_type == 0U ||
        file_type == (if directory { 0x4000U } else { 0x8000U })
      ) else {
      raise InvalidArchive
    }
    seen.insert(key)
    if directory || key.has_prefix("__MACOSX/") {
      continue
    }
    if is_markdown(key) {
      guard markdown is None else { raise InvalidArchive }
      guard entry.data().length() <= markdown_limit else { raise TooLarge }
      markdown = Some((key, entry.data()))
    } else {
      files[key] = entry.data()
    }
  }
  guard markdown is Some((name, markdown)) else { raise InvalidArchive }
  { name, markdown, files, }
}

///|
pub fn ImportPackage::resolve(
  self : ImportPackage,
  target : String,
) -> (String, BytesView)? {
  let target = target
    .split("#")
    .next()
    .unwrap_or("")
    .split("?")
    .next()
    .unwrap_or("")
    .to_owned()
  let path = decode_component(target).unwrap_or(target)
  let path = if path.has_prefix("./") { path[2:].to_owned() } else { path }
  guard safe_path(path) else { return None }
  let key = match self.name.rev_find("/") {
    Some(index) => self.name[:index + 1].to_owned() + path
    None => path
  }
  self.files.get(key).map(bytes => (key, bytes))
}

///|
pub fn write_package(
  markdown_name : String,
  markdown : BytesView,
  assets : Array[(String, Bytes)],
) -> Bytes raise TransferError {
  let archive = @zip.Archive()
  archive.insert(markdown_name, markdown, compression=Store)
  for asset in assets {
    archive.insert(asset.0, asset.1[:], compression=Store)
  }
  @zip.write(archive, max_output_bytes=archive_limit) catch {
    @zip.ZipError(LimitExceeded(..), _) => raise TooLarge
    _ => raise InvalidArchive
  }
}

///|
fn hex_value(byte : Byte) -> Int32? {
  if byte >= b'0' && byte <= b'9' {
    Some(byte.to_int() - b'0'.to_int())
  } else if byte >= b'a' && byte <= b'f' {
    Some(byte.to_int() - b'a'.to_int() + 10)
  } else if byte >= b'A' && byte <= b'F' {
    Some(byte.to_int() - b'A'.to_int() + 10)
  } else {
    None
  }
}

///|
pub fn decode_component(value : String) -> String? {
  let input = @utf8.encode(value)
  let bytes = []
  let mut index = 0
  while index < input.length() {
    if input[index] == b'%' {
      guard index + 2 < input.length() &&
        hex_value(input[index + 1]) is Some(high) &&
        hex_value(input[index + 2]) is Some(low) else {
        return None
      }
      bytes.push((high * 16 + low).to_byte())
      index += 3
    } else {
      bytes.push(input[index])
      index += 1
    }
  }
  Some(@utf8.decode(Bytes::from_array(bytes))) catch {
    _ => None
  }
}

///|
pub fn encode_component(value : String) -> String {
  let output = StringBuilder()
  let hex = [
    '0', '1', '2', '3', '4', '5', '6', '7', '8', '9', 'A', 'B', 'C', 'D', 'E', 'F',
  ]
  for byte in @utf8.encode(value) {
    if (byte >= b'a' && byte <= b'z') ||
      (byte >= b'A' && byte <= b'Z') ||
      (byte >= b'0' && byte <= b'9') ||
      byte == b'-' ||
      byte == b'_' ||
      byte == b'.' ||
      byte == b'~' {
      output.write_char(byte.to_int().to_char().unwrap())
    } else {
      output.write_char('%')
      output.write_char(hex[byte.to_int() / 16])
      output.write_char(hex[byte.to_int() % 16])
    }
  }
  output.to_string()
}
