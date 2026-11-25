///|
fn shell_asset_type(path : StringView) -> String? {
  guard path.has_prefix("/shell/") else { return None }
  if path.has_suffix(".js") || path.has_suffix(".mjs") {
    Some("text/javascript; charset=utf-8")
  } else if path.has_suffix(".css") {
    Some("text/css; charset=utf-8")
  } else if path.has_suffix(".wasm") {
    Some("application/wasm")
  } else {
    None
  }
}

///|
fn accepts_shell_gzip(headers : @moonback.Headers) -> Bool {
  let mut wildcard = false
  for entry in headers.get_list("Accept-Encoding") {
    let parts = entry.split(";").collect()
    let name = parts[0].trim().to_owned().to_lower()
    if name == "gzip" || name == "*" {
      let accepted = if parts.length() == 1 {
        true
      } else {
        match parts[1].split("=").collect() {
          [key, value] if key.trim().to_owned().to_lower() == "q" =>
            try {
              let quality = @string.parse_double(value.trim())
              quality > 0 && quality <= 1
            } catch {
              _ => false
            }
          _ => false
        }
      }
      if name == "gzip" {
        return accepted
      }
      wildcard = accepted
    }
  }
  wildcard
}

///|
fn compressed_shell_assets(
  root : String,
  identity : @moonback.Handler,
) -> @moonback.Handler {
  let precompressed = @static.new(root~)
  (req, res) => {
    guard shell_asset_type(req.path) is Some(content_type) else {
      identity(req, res)
      return
    }
    let varied = @moonback.Responder((status, headers) => {
      let headers = headers.to_mut()
      headers.set("Vary", "Accept-Encoding")
      res.respond(status~, headers~)
    })
    if accepts_shell_gzip(req.headers) {
      let serve = precompressed.apply((_req, _res) => identity(req, varied))
      let path = req.path.to_owned() + ".gz"
      serve(
        { ..req, path: path.clamped_view(), },
        @moonback.Responder((status, headers) => {
          let headers = headers.to_mut()
          if status == 200 {
            headers.set("Content-Type", content_type)
            headers.set("Content-Encoding", "gzip")
          }
          varied.respond(status~, headers~)
        }),
      )
    } else {
      identity(req, varied)
    }
  }
}
