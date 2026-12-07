///|
pub suberror RemoteImageUnavailable

///|
pub(all) struct RemoteImage {
  size : Int32
  sha256 : String
  content_type : String
}

///|
fn remote_image_host(url : String) -> String? {
  guard url.has_prefix("https://") &&
    url.length() <= 4096 &&
    url
    .iter()
    .all(ch => ch.to_int() > 32 && ch.to_int() < 127 && ch != '\\' && ch != '#') else {
    return None
  }
  let authority = url[8:]
    .split("/")
    .iter()
    .head()
    .unwrap_or("")
    .split("?")
    .iter()
    .head()
    .unwrap_or("")
    .to_owned()
  let host = if authority.has_suffix(":443") {
    authority[:authority.length() - 4].to_owned()
  } else {
    authority
  }
  let parts = host.split(".").iter().to_array()
  guard host.length() <= 253 &&
    parts.length() > 1 &&
    parts.all(part => {
      !part.is_empty() &&
      part.length() <= 63 &&
      !part.has_prefix("-") &&
      !part.has_suffix("-") &&
      part
      .iter()
      .all(ch => ch.is_ascii_alphabetic() || ch.is_ascii_digit() || ch == '-')
    }) &&
    parts.last().unwrap().iter().any(ch => ch.is_ascii_alphabetic()) else {
    return None
  }
  Some(host.to_lower())
}

///|
fn remote_image_public_ipv4(ip : UInt32) -> Bool {
  let first = ip >> 24
  let second = (ip >> 16) & 255U
  let third = (ip >> 8) & 255U
  first > 0U &&
  first < 224U &&
  first != 10U &&
  first != 127U &&
  !(first == 100U && second >= 64U && second <= 127U) &&
  !(first == 169U && second == 254U) &&
  !(first == 172U && second >= 16U && second <= 31U) &&
  !(first == 192U &&
  (
    second == 168U ||
    (second == 0U && [0U, 2U].contains(third)) ||
    (second == 88U && third == 99U)
  )) &&
  !(first == 198U &&
  ([18U, 19U].contains(second) || (second == 51U && third == 100U))) &&
  !(first == 203U && second == 0U && third == 113U)
}

///|
async fn download_remote_image_hop(
  url : String,
  path : String,
  max_bytes : Int32,
) -> (String, String, RemoteImage?) {
  guard remote_image_host(url) is Some(host) else {
    raise RemoteImageUnavailable
  }
  let address = @socket.Addr::resolve(host, port=443, protocol=OnlyV4) catch {
    _ => raise RemoteImageUnavailable
  }
  guard !address.is_ipv6() && remote_image_public_ipv4(address.ip()) else {
    raise RemoteImageUnavailable
  }
  let address = address.to_string()
  let ip = address[:address.length() - 4].to_owned()
  let curl = @env.get_env_var("OURDOCS_CURL").unwrap_or("/usr/bin/curl")
  guard curl.has_prefix("/") else { raise StorageUnavailable }
  let arguments = [
    "--disable",
    "--silent",
    "--globoff",
    "--proto",
    "=https",
    "--noproxy",
    "*",
    "--resolve",
    "\{host}:443:\{ip}",
    "--connect-timeout",
    "4",
    "--max-time",
    "12",
    "--max-filesize",
    max_bytes.to_string(),
    "--header",
    "Accept: image/png,image/jpeg,image/webp",
    "--write-out",
    "%{stderr}%{http_code}\\n%{redirect_url}",
    "--url",
    url,
  ]
  let file = @fs.create(path, allow_existing=false, permission=0o600)
  defer file.close()
  let (body, body_target) = @process.read_from_process()
  let (details, details_target) = @process.read_from_process()
  defer body.close()
  defer details.close()
  @async.with_task_group() <| group => {
    let process = group.spawn(() => {
      @process.run(
        curl,
        arguments[:],
        stdout=body_target,
        stderr=details_target,
        inherit_env=false,
        cancel_handler=@process.hard_cancel(),
      )
    })
    let metadata = group.spawn(() => {
      let buffer = @buffer.Buffer()
      while details.read_some(max_len=4096) is Some(chunk) {
        guard buffer.length() + chunk.length() <= 8192 else {
          raise RemoteImageUnavailable
        }
        buffer.write_bytesview(chunk[:])
      }
      @utf8.decode(buffer.to_bytes())
    })
    let digest = @crypto.SHA256::new()
    let prefix = @buffer.Buffer()
    let mut size = 0
    while body.read_some(max_len=65536) is Some(chunk) {
      guard chunk.length() <= max_bytes - size else { raise UploadTooLarge }
      if prefix.length() < 12 {
        prefix.write_bytesview(chunk[:chunk.length().min(12 - prefix.length())])
      }
      digest.update(chunk)
      file.write(chunk)
      size += chunk.length()
    }
    let status = process.wait()
    let headers = metadata.wait().split("\n").iter().to_array()
    if status == 63 {
      raise UploadTooLarge
    }
    guard status == 0 && headers.length() == 2 else {
      raise RemoteImageUnavailable
    }
    let response = headers[0].to_owned()
    let redirect = headers[1].to_owned()
    let image = image_content_type(prefix.to_bytes()).map(content_type => RemoteImage::{
      size,
      content_type,
      sha256: @crypto.bytes_to_hex_string(digest.finalize()),
    })
    (response, redirect, image)
  }
}

///|
pub async fn download_remote_image(
  url : String,
  path : String,
  max_bytes : Int32,
) -> RemoteImage {
  @async.with_timeout(15000, () => {
    let mut url = url
    for hop in 0..<4 {
      let (status, redirect, image) = download_remote_image_hop(
        url, path, max_bytes,
      )
      if status == "200" {
        guard image is Some(image) else { raise UploadInvalid }
        return image
      }
      guard hop < 3 &&
        ["301", "302", "303", "307", "308"].contains(status) &&
        !redirect.is_empty() else {
        raise RemoteImageUnavailable
      }
      @fs.remove(path)
      url = redirect
    }
    raise RemoteImageUnavailable
  })
}
