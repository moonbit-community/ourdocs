///|
fn cli_command() -> @argparse.Command {
  let single = @argparse.ValueRange::single()
  let source = @argparse.OptionArg(
    "file",
    long="file",
    short='f',
    default_values=["-"],
    about="Read UTF-8 Markdown from a file or use - for stdin (default).",
  )
  let request_id = @argparse.OptionArg(
    "request-id",
    long="request-id",
    required=true,
    about="32 lowercase hex characters. Reuse with identical input to retry.",
  )
  @argparse.Command(
    "ourdocs",
    about="Read and write documents through the Ourdocs REST API.",
    subcommand_required=true,
    options=[
      OptionArg(
        "url",
        long="url",
        env="OURDOCS_URL",
        global=true,
        about="Ourdocs server origin.",
      ),
    ],
    subcommands=[
      Command("spaces", about="List spaces available to the token."),
      Command(
        "search",
        about="Search document titles and text blocks in a space.",
        positionals=[
          PositionArg("space", num_args=single),
          PositionArg("query", num_args=single),
        ],
        options=[
          OptionArg(
            "limit",
            long="limit",
            about="Maximum results in one page (1–50).",
          ),
          OptionArg(
            "cursor",
            long="cursor",
            about="Resume from the previous next_cursor.",
          ),
        ],
      ),
      Command(
        "read",
        about="Read a document and its revision.",
        positionals=[PositionArg("document", num_args=single)],
        flags=[
          FlagArg(
            "markdown",
            long="markdown",
            about="Print just the Markdown body.",
          ),
        ],
      ),
      Command(
        "create",
        about="Create a document from Markdown.",
        positionals=[PositionArg("space", num_args=single)],
        options=[
          OptionArg(
            "title",
            long="title",
            required=true,
            about="Document title.",
          ),
          OptionArg("folder", long="folder", about="Destination folder ID."),
          source,
          request_id,
        ],
      ),
      Command(
        "append",
        about="Append Markdown at a known body revision.",
        positionals=[PositionArg("document", num_args=single)],
        options=[
          OptionArg(
            "revision",
            long="revision",
            required=true,
            about="Expected body_revision.",
          ),
          source,
          request_id,
        ],
      ),
    ],
  )
}

///|
fn cli_value(args : @argparse.Matches, name : String) -> String? {
  args.values.get(name).bind(values => values.get(0))
}

///|
fn cli_required(args : @argparse.Matches, name : String) -> String raise {
  guard cli_value(args, name) is Some(value) else { fail("Missing \{name}.") }
  value
}

///|
fn cli_origin(url : String) -> String raise {
  let origin = if url.has_suffix("/") {
    url[:url.length() - 1].to_owned()
  } else {
    url
  }
  guard origin =~ re"^https?://([a-zA-Z0-9.\-]+|\[[0-9a-fA-F:]+\])(:[0-9]+)?$" else {
    fail("Set OURDOCS_URL or --url to an HTTP(S) origin without a path.")
  }
  guard origin.has_prefix("https://") ||
    origin =~ re"^http://(localhost|127\.0\.0\.1|\[::1\])(:[0-9]+)?$" else {
    fail("Use HTTPS for remote Ourdocs servers.")
  }
  origin
}

///|
fn cli_token() -> String raise {
  guard @env.get_env_var("OURDOCS_TOKEN") is Some(token) &&
    token =~ re"^odmcp_[0-9a-f]{64}$" else {
    fail("Set OURDOCS_TOKEN to a valid Ourdocs access token.")
  }
  token
}

///|
async fn cli_read_bytes(
  reader : &@io.BinaryReader,
  limit : Int32,
  message : String,
) -> Bytes {
  let buffer = @buffer.Buffer()
  while reader.read() is Some(chunk) {
    if chunk.length() > limit - buffer.length() {
      fail(message)
    }
    buffer.write_bytesview(chunk[:])
  }
  buffer.to_bytes()
}

///|
async fn cli_markdown(args : @argparse.Matches) -> String {
  let path = cli_value(args, "file").unwrap_or("-")
  let limit = 512 * 1024
  let message = "Markdown input exceeds 512 KiB."
  let bytes = if path == "-" {
    cli_read_bytes(stdin, limit, message)
  } else {
    let file = @fs.open(path, mode=ReadOnly)
    defer file.close()
    cli_read_bytes(file, limit, message)
  }
  @utf8.decode(bytes) catch {
    _ => fail("Markdown must be valid UTF-8.")
  }
}

///|
fn cli_segment(value : String) -> String {
  @percent.encode(value)
}

///|
async fn cli_request(
  endpoint : String,
  token : String,
  body : Json?,
) -> (Int32, Json?) {
  let headers : @http.Headers = {
    "Authorization": "Bearer " + token,
    "Accept": "application/json",
  }
  let verb = if body is Some(_) { @http.Post } else { @http.Get }
  if body is Some(_) {
    headers["Content-Type"] = "application/json"
  }
  let connection = @http.request_stream(verb, endpoint, headers~)
  defer connection.close()
  if body is Some(value) {
    connection.write(@utf8.encode(value.stringify()))
  }
  let head = connection.end_request()
  let bytes = cli_read_bytes(
    connection,
    16 * 1024 * 1024,
    "The server response is too large.",
  )
  let json = Some(@json.parse(@utf8.decode(bytes))) catch { _ => None }
  (head.code, json)
}

///|
async fn cli_run(
  name : String,
  args : @argparse.Matches,
  origin : String,
  token : String,
) -> Int32 {
  let (path, body) = match name {
    "spaces" => ("/spaces", None)
    "search" => {
      let space = cli_segment(cli_required(args, "space"))
      let query = @percent.encode(cli_required(args, "query"))
      let params = ["query=" + query]
      for key in ["limit", "cursor"] {
        if cli_value(args, key) is Some(value) {
          params.push(key + "=" + @percent.encode(value))
        }
      }
      ("/spaces/" + space + "/documents?" + params.join("&"), None)
    }
    "read" =>
      ("/documents/" + cli_segment(cli_required(args, "document")), None)
    "create" => {
      let space = cli_segment(cli_required(args, "space"))
      let fields : Map[String, Json] = {
        "title": Json(cli_required(args, "title")),
        "request_id": Json(cli_required(args, "request-id")),
        "markdown": Json(cli_markdown(args)),
      }
      if cli_value(args, "folder") is Some(folder) {
        fields["folder_id"] = Json(folder)
      }
      ("/spaces/" + space + "/documents", Some(Json(fields)))
    }
    "append" => {
      let doc = cli_segment(cli_required(args, "document"))
      let revision = @string.parse_int(cli_required(args, "revision")) catch {
        _ => fail("--revision must be a positive integer.")
      }
      guard revision > 0 else { fail("--revision must be a positive integer.") }
      (
        "/documents/" + doc + "/append",
        Some({
          "request_id": Json(cli_required(args, "request-id")),
          "expected_revision": Json(revision),
          "markdown": Json(cli_markdown(args)),
        }),
      )
    }
    _ => fail("Select an Ourdocs command.")
  }
  let (status, response) = @async.with_timeout(30000, () => {
    cli_request(origin + "/api/v1" + path, token, body)
  })
  if status < 200 || status >= 300 {
    let error = match response {
      Some({ "error": Object(_), .. }) => response.unwrap()
      _ =>
        {
          "error": {
            "code": "http_error",
            "message": "Unexpected HTTP status \{status}.",
          },
        }
    }
    eprintln(error.stringify())
    return 1
  }
  guard response is Some(value) else { fail("The server did not return JSON.") }
  if name == "read" && args.flags.get("markdown") == Some(true) {
    guard value is { "markdown": String(markdown), .. } else {
      fail("The server did not return Markdown.")
    }
    stdout.write(@utf8.encode(markdown))
  } else {
    println(value.stringify())
  }
  0
}

///|
async fn main {
  let status = try {
    let parsed = cli_command().parse(env=@env.get_env_vars())
    guard parsed.subcommand is Some((name, args)) else {
      fail("Select an Ourdocs command.")
    }
    let url = cli_required(parsed, "url") catch {
      _ => fail("Set OURDOCS_URL or pass --url.")
    }
    cli_run(name, args, cli_origin(url), cli_token())
  } catch {
    Failure(message) => {
      eprintln(message)
      2
    }
    error => {
      eprintln(error.to_string())
      1
    }
  }
  if status != 0 {
    @env.exit(status)
  }
}
