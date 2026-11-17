///|
/// The server only binds loopback. With a trusted local proxy, use the last
/// forwarded address appended by nginx, never a client-supplied prefix.
fn account_proxy_ip(
  peer : String,
  forwarded : String,
  trusted : Bool,
) -> String {
  if !trusted || (peer != "127.0.0.1" && peer != "::1") {
    return peer
  }
  let addresses = forwarded.split(",").to_array()
  let address = addresses
    .last()
    .map(value => value.trim().to_owned())
    .unwrap_or("")
  if address.is_empty() ||
    address.length() > 45 ||
    !address
    .iter()
    .all(ch => {
      ch.is_ascii_digit() ||
      (ch >= 'a' && ch <= 'f') ||
      (ch >= 'A' && ch <= 'F') ||
      ch == ':' ||
      ch == '.'
    }) {
    peer
  } else {
    address.to_lower()
  }
}

///|
fn account_client_key(
  req : @moonback.Request,
  scope : String,
  trusted : Bool,
) -> String {
  let peer = req.ip().map(value => value.to_owned()).unwrap_or("unknown")
  let forwarded = req.headers
    .get_all("X-Forwarded-For")
    .last()
    .map(value => value.to_owned())
    .unwrap_or("")
  scope + ":" + account_proxy_ip(peer, forwarded, trusted)
}
