///|
fn mcp_error(message : String) -> @mcp_tools.ToolResult raise {
  @mcp_tools.ToolResult::new(
    content=[@mcp_types.text_block(message)],
    is_error=true,
  )
}

///|
fn mcp_json_result(value : Json) -> @mcp_tools.ToolResult raise {
  match value {
    Object(fields) =>
      @mcp_tools.ToolResult::new(
        content=[@mcp_types.text_block(value.stringify())],
        structured_content=fields,
      )
    _ =>
      @mcp_tools.ToolResult::new(content=[
        @mcp_types.text_block(value.stringify()),
      ])
  }
}

///|
fn mcp_json_error(value : Json) -> @mcp_tools.ToolResult raise {
  match value {
    Object(fields) =>
      @mcp_tools.ToolResult::new(
        content=[@mcp_types.text_block(value.stringify())],
        structured_content=fields,
        is_error=true,
      )
    _ => mcp_error(value.stringify())
  }
}

///|
fn mcp_identity(
  db : @store.Store,
  context : @mcp_context.Context,
  stdio_token : String?,
) -> @store.McpIdentity? raise {
  if context.subject() is Some(subject) {
    let claims = context.claims()
    let scopes = match claims.get("scope") {
      Some(String(scopes)) => scopes
      _ => return None
    }
    guard scopes == "read" || scopes == "read write" else { return None }
    guard db.mcp_identity_by_user(subject) is Some(user) else { return None }
    let space_ids = match claims.get("space_ids") {
      Some(Array(values)) =>
        values.filter_map(value => {
          match value {
            String(id) => Some(id)
            _ => None
          }
        })
      _ => return None
    }
    guard !space_ids.is_empty() else { return None }
    return Some({ user, scopes, space_ids, })
  }
  match stdio_token {
    Some(token) => db.mcp_identity(token)
    None => None
  }
}

///|
fn mcp_scoped_result(
  db : @store.Store,
  context : @mcp_context.Context,
  stdio_token : String?,
  write~ : Bool = false,
) -> @store.McpIdentity? raise {
  guard mcp_identity(db, context, stdio_token) is Some(identity) else {
    return None
  }
  guard identity.can_read() && (!write || identity.can_write()) else {
    return None
  }
  Some(identity)
}

///|
fn mcp_schema(properties : Map[String, Json], required : Array[String]) -> Json {
  {
    "type": "object",
    "properties": Json(properties),
    "required": Json(required),
    "additionalProperties": false,
  }
}

///|
fn mcp_string_property(description : String) -> Json {
  { "type": "string", "description": description }
}

///|
fn mcp_string(args : Map[String, Json], name : String) -> String? {
  match args.get(name) {
    Some(String(value)) => Some(value)
    _ => None
  }
}

///|
fn mcp_annotations(read_only : Bool) -> @mcp_types.ToolAnnotations {
  {
    title: None,
    read_only_hint: Some(read_only),
    destructive_hint: Some(false),
    idempotent_hint: Some(true),
    open_world_hint: Some(false),
  }
}

///|
fn mcp_integer(args : Map[String, Json], name : String) -> Int32? {
  match args.get(name) {
    Some(Number(value, ..)) if value >= 1.0 &&
      value <= 2147483647.0 &&
      value == value.to_int().to_double() => Some(value.to_int())
    _ => None
  }
}

///|
fn mcp_server(
  db : @store.Store,
  stdio_token : String?,
  publish : (String, @store.DocumentState) -> Unit raise,
) -> @mcp.Server {
  let server = @mcp.Server::new(
    "ourdocs",
    version="2.0.0",
    title="Ourdocs",
    instructions="Search, read, create, and append Markdown documents in spaces available to the authenticated Ourdocs user. Writes check revisions and are idempotent when a request ID is reused with the same input.",
    ttl_ms=0,
    scope=@mcp.Scope::Private,
  )
  server.tool_context(
    "list_spaces",
    (_args, context) => {
      guard mcp_scoped_result(db, context, stdio_token) is Some(identity) else {
        return mcp_error(
          "A valid Ourdocs MCP token with read access is required.",
        )
      }
      mcp_json_result({
        "spaces": @json.to_json(
          db
          .spaces(identity.user)
          .filter(space => identity.allows_space(space.space.id)),
        ),
      })
    },
    annotations=mcp_annotations(true),
    input_schema=mcp_schema({}, []),
    title="List spaces",
    description="List spaces the authenticated Ourdocs user can access.",
  )
  let search_schema = mcp_schema(
    {
      "space_id": mcp_string_property("Space ID to search within."),
      "query": mcp_string_property(
        "Text to find in document titles or body blocks.",
      ),
      "cursor": {
        "type": "string",
        "description": "Cursor returned by the previous page.",
      },
      "limit": { "type": "integer", "minimum": 1, "maximum": 50 },
    },
    ["space_id", "query"],
  )
  server.tool_context(
    "search_documents",
    (args, context) => {
      guard mcp_scoped_result(db, context, stdio_token) is Some(identity) else {
        return mcp_error(
          "A valid Ourdocs MCP token with read access is required.",
        )
      }
      guard mcp_string(args, "space_id") is Some(space) &&
        mcp_string(args, "query") is Some(query) else {
        return mcp_error("space_id and query are required.")
      }
      guard identity.allows_space(space) else {
        return mcp_error("This MCP token is not allowed to use that space.")
      }
      let cursor = mcp_string(args, "cursor")
      let limit = mcp_integer(args, "limit").unwrap_or(20)
      mcp_json_result(
        @json.to_json(
          db.search_documents_for_mcp(
            identity.user,
            space,
            query,
            cursor,
            limit,
          ),
        ),
      )
    },
    annotations=mcp_annotations(true),
    input_schema=search_schema,
    title="Search documents",
    description="Search titles and canonical document body blocks in one accessible space. Results include a short excerpt, the matching block ID, and revision numbers. Chinese text is matched as a literal substring.",
  )
  server.tool_context(
    "read_document",
    (args, context) => {
      guard mcp_scoped_result(db, context, stdio_token) is Some(identity) else {
        return mcp_error(
          "A valid Ourdocs MCP token with read access is required.",
        )
      }
      guard mcp_string(args, "document_id") is Some(id) else {
        return mcp_error("document_id is required.")
      }
      guard db.document_for_mcp(identity, id) is Some(_) else {
        return mcp_error("Document not found or access denied.")
      }
      match db.read_document_for_mcp(identity.user, id) {
        Some(document) => mcp_json_result(document)
        None => mcp_error("Document not found or access denied.")
      }
    },
    annotations=mcp_annotations(true),
    input_schema=mcp_schema(
      { "document_id": mcp_string_property("Document ID.") },
      ["document_id"],
    ),
    title="Read document",
    description="Read a document as Markdown. The result includes body_revision and title_revision for safe follow-up edits.",
  )
  server.tool_context(
    "create_document",
    (args, context) => {
      guard mcp_scoped_result(db, context, stdio_token, write=true)
        is Some(identity) else {
        return mcp_error(
          "A valid Ourdocs MCP token with read and write access is required.",
        )
      }
      guard mcp_string(args, "space_id") is Some(space) &&
        mcp_string(args, "title") is Some(title) &&
        mcp_string(args, "markdown") is Some(markdown) &&
        mcp_string(args, "request_id") is Some(request_id) else {
        return mcp_error(
          "space_id, title, markdown, and request_id are required.",
        )
      }
      guard identity.allows_space(space) else {
        return mcp_error("This MCP token is not allowed to use that space.")
      }
      let folder = mcp_string(args, "folder_id")
      let (document, created, warnings) = db.create_document_for_mcp(
        identity.user,
        space,
        folder,
        title,
        markdown,
        request_id,
      ) catch {
        _ =>
          return mcp_error(
            "Document creation failed. Check the space, title, folder, and Markdown, then retry with the same request_id.",
          )
      }
      mcp_json_result({
        "document": document.to_json(),
        "created": Json(created),
        "warnings": @json.to_json(warnings),
      })
    },
    annotations=mcp_annotations(false),
    input_schema=mcp_schema(
      {
        "space_id": mcp_string_property("Destination space ID."),
        "folder_id": mcp_string_property("Optional destination folder ID."),
        "title": mcp_string_property("Document title."),
        "markdown": mcp_string_property("Initial Markdown body."),
        "request_id": mcp_string_property(
          "Stable 32-character lowercase hexadecimal idempotency key for this create action.",
        ),
      },
      ["space_id", "title", "markdown", "request_id"],
    ),
    title="Create document",
    description="Create a Markdown document in a space or folder. Reuse request_id and identical arguments when retrying an uncertain call.",
  )
  server.tool_context(
    "append_document",
    (args, context) => {
      guard mcp_scoped_result(db, context, stdio_token, write=true)
        is Some(identity) else {
        return mcp_error(
          "A valid Ourdocs MCP token with read and write access is required.",
        )
      }
      guard mcp_string(args, "document_id") is Some(id) &&
        mcp_string(args, "markdown") is Some(markdown) &&
        mcp_string(args, "request_id") is Some(request_id) &&
        mcp_integer(args, "expected_revision") is Some(revision) else {
        return mcp_error(
          "document_id, markdown, expected_revision, and request_id are required.",
        )
      }
      guard db.document_for_mcp(identity, id) is Some(_) else {
        return mcp_error("Document not found or access denied.")
      }
      let (result, warnings) = db.append_document_for_mcp(
        identity.user,
        id,
        markdown,
        revision,
        request_id,
      ) catch {
        @store.McpRequestConflict =>
          return mcp_json_error({
            "error": "idempotency_conflict",
            "message": "This request ID was already used with different input.",
          })
        _ =>
          return mcp_error(
            "Document append failed. For an uncertain outcome, retry with the same request_id and arguments.",
          )
      }
      match result {
        @store.Saved(state) => {
          publish(id, state)
          mcp_json_result({
            "document_id": Json(id),
            "body_revision": Json(state.revision.to_double()),
            "updated_at": Json(state.updated_at),
            "warnings": @json.to_json(warnings),
          })
        }
        @store.Conflict(state) =>
          mcp_json_error({
            "error": Json("revision_conflict"),
            "message": Json(
              "The document changed after it was read. Read it again and retry with the new revision.",
            ),
            "body_revision": Json(state.revision.to_double()),
          })
        @store.Missing => mcp_error("Document not found or access denied.")
        @store.Invalid =>
          mcp_error("The Markdown append or idempotency key is invalid.")
        @store.TooLarge =>
          mcp_error("The Markdown append exceeds the supported size limit.")
      }
    },
    annotations=mcp_annotations(false),
    input_schema=mcp_schema(
      {
        "document_id": mcp_string_property("Document ID."),
        "markdown": mcp_string_property(
          "Markdown to append at the end of the document.",
        ),
        "expected_revision": { "type": "integer", "minimum": 1 },
        "request_id": mcp_string_property(
          "Stable 32-character lowercase hexadecimal idempotency key for this append action.",
        ),
      },
      ["document_id", "markdown", "expected_revision", "request_id"],
    ),
    title="Append to document",
    description="Append Markdown only when expected_revision matches the current body revision. On revision_conflict, read the latest document and retry with a new request_id.",
  )
  server.template_context(
    "ourdocs://documents/{document_id}",
    (args, context) => {
      guard mcp_scoped_result(db, context, stdio_token) is Some(identity) else {
        raise @mcp_exceptions.NotFound("Document not found or access denied.")
      }
      guard mcp_string(args, "document_id") is Some(id) else {
        raise @mcp_exceptions.NotFound("Document not found or access denied.")
      }
      guard db.document_for_mcp(identity, id) is Some(_) else {
        raise @mcp_exceptions.NotFound("Document not found or access denied.")
      }
      guard db.read_document_for_mcp(identity.user, id) is Some(document) else {
        raise @mcp_exceptions.NotFound("Document not found or access denied.")
      }
      match document {
        Object(fields) => {
          let markdown = match fields.get("markdown") {
            Some(String(value)) => value
            _ => ""
          }
          let meta = {
            "document_id": Json(id),
            "body_revision": fields.get("body_revision").unwrap_or(Json::null()),
            "title_revision": fields
            .get("title_revision")
            .unwrap_or(Json::null()),
          }
          @mcp_resources.RawResourceValue::Ready(
            @mcp_resources.ResourceResult::new(
              [
                @mcp_resources.ResourceContent::new(
                  @mcp_resources.Text(markdown),
                  mime_type="text/markdown",
                ),
              ],
              meta~,
            ),
          )
        }
        _ => @mcp_resources.RawResourceValue::Text("")
      }
    },
    name="document",
    title="Ourdocs document",
    description="Markdown snapshot of a document the authenticated user can access.",
    mime_type="text/markdown",
  )
  server
}

///|
async fn serve_mcp_stdio(db : @store.Store) -> Unit {
  let token = @env.get_env_var("OURDOCS_MCP_TOKEN")
  let server = mcp_server(db, token, (_id, _state) => ())
  server.run_stdio()
}

///|
fn parse_bearer(value : String) -> String? {
  match value.find(" ") {
    Some(index) if value[:index].to_lower() == "bearer" =>
      Some(value[index + 1:].trim().to_owned())
    _ => None
  }
}

///|
async fn mcp_auth_required(res : @moonback.Responder) -> Unit {
  let headers = private_headers()
  headers["WWW-Authenticate"] = "Bearer realm=\"Ourdocs MCP\""
  res.send_json(
    { "message": "A valid MCP bearer token is required." },
    status=401,
    headers~,
  )
}

///|
fn mcp_http_headers(req : @moonback.Request) -> Map[String, String] {
  let headers : Map[String, String] = Map([])
  for name in ["mcp-protocol-version", "mcp-method", "mcp-name"] {
    if req.headers.get(name) is Some(value) {
      headers[name] = value.to_owned()
    }
  }
  headers
}

///|
async fn mcp_http_error(
  res : @moonback.Responder,
  message : String,
  status : Int32,
) -> Unit {
  res.send_json(
    { "error": { "code": "mcp_transport", "message": Json(message) } },
    status~,
    headers=private_headers(),
  )
}

///|
fn mcp_rpc_error(id : Json, code : Int32, message : String) -> Json {
  {
    "jsonrpc": "2.0",
    "id": id,
    "error": { "code": Json(code), "message": Json(message) },
  }
}

///|
let mcp_http_protocol_version = "2026-07-28"

///|
fn mcp_http_status(response : Json) -> Int32 {
  match response {
    { "error": { "code": Number(code, ..), .. }, .. } if code == -32601.0 => 404
    { "error": { "code": Number(code, ..), .. }, .. } if code == -32603.0 => 500
    { "error": { "code": Number(code, ..), .. }, .. } if code == -32700.0 ||
      code == -32600.0 ||
      code == -32602.0 ||
      (code >= -32022.0 && code <= -32020.0) => 400
    _ => 200
  }
}

///|
fn mcp_header_name(value : String) -> String? {
  guard value.has_prefix("=?base64?") && value.has_suffix("?=") else {
    return Some(value)
  }
  guard value.length() >= 11 else { return None }
  let bytes = @base64.decode(value[9:value.length() - 2]) catch {
    _ => return None
  }
  Some(@utf8.decode(bytes)) catch {
    _ => None
  }
}

///|
fn mcp_request_headers_match(
  message : Json,
  headers : Map[String, String],
) -> Bool {
  guard message
    is { "method": String(operation_name), "params": Object(params), .. } else {
    return false
  }
  guard headers.get("mcp-protocol-version") is Some(version) &&
    !version.is_empty() &&
    headers.get("mcp-method") == Some(operation_name) &&
    params.get("_meta") is Some(Object(meta)) &&
    meta.get("io.modelcontextprotocol/protocolVersion") == Some(Json(version)) else {
    return false
  }
  let header_name = headers.get("mcp-name").bind(mcp_header_name)
  let named = match operation_name {
    "tools/call" | "prompts/get" => params.get("name")
    "resources/read" => params.get("uri")
    _ => None
  }
  if named is Some(String(name)) {
    header_name == Some(name)
  } else {
    true
  }
}

///|
fn mcp_origin_allowed(req : @moonback.Request, origin : String) -> Bool {
  if req.headers.get("origin") is Some(value) && value.to_owned() != origin {
    return false
  }
  let host = origin
    .replace_all(old="https://", new="")
    .replace_all(old="http://", new="")
    .split("/")
    .next()
    .unwrap_or("")
    .to_owned()
    .to_lower()
  req.headers.get("host").map(value => value.to_owned().to_lower()) ==
  Some(host)
}

///|
fn register_mcp_route(
  ctx : @moonback.ModuleContext,
  db : @store.Store,
  origins : Array[String],
  rooms : Rooms,
) -> Unit raise {
  let server = mcp_server(db, None, (id, state) => rooms.publish(db, id, state))
  let method_not_allowed : async (@moonback.Request, @moonback.Responder) -> Unit = (
    _req,
    res,
  ) => {
    let headers = private_headers()
    headers["Allow"] = "POST"
    res.send_void(status=405, headers~)
  }
  ctx.get("/mcp", method_not_allowed)
  ctx.add_route(Delete, "/mcp", method_not_allowed)
  ctx.post("/mcp", (req, res) => {
    if !origins.any(origin => mcp_origin_allowed(req, origin)) {
      mcp_http_error(res, "Request Origin or Host is not allowed.", 403)
      return
    }
    guard req.headers
      .get("authorization")
      .bind(value => parse_bearer(value.to_owned()))
      is Some(token) &&
      db.mcp_identity(token) is Some(_) else {
      mcp_auth_required(res)
      return
    }
    guard req.headers.get("content-type") is Some(content_type) &&
      content_type.split(";").next().map(value => value.trim().to_lower()) ==
      Some("application/json") else {
      mcp_http_error(res, "MCP requests require application/json.", 415)
      return
    }
    guard req.headers.get("accept") is Some(accept) &&
      accept.contains("application/json") &&
      accept.contains("text/event-stream") else {
      mcp_http_error(
        res, "Accept must include application/json and text/event-stream.", 406,
      )
      return
    }
    let body = metadata_body(req, max_size=524288)
    guard body is Some(message) else {
      res.send_json(
        mcp_rpc_error(Json::null(), -32700, "Invalid or oversized MCP request."),
        status=400,
        headers=private_headers(),
      )
      return
    }
    // The token and its space membership can change while reading the body.
    guard db.mcp_identity(token) is Some(identity) else {
      mcp_auth_required(res)
      return
    }
    let headers = mcp_http_headers(req)
    guard mcp_request_headers_match(message, headers) else {
      res.send_json(
        mcp_rpc_error(
          @mcp.request_id_of(message).unwrap_or(Json::null()),
          -32020,
          "MCP request headers do not match the JSON-RPC body.",
        ),
        status=400,
        headers=private_headers(),
      )
      return
    }
    let requested_version = headers["mcp-protocol-version"]
    if requested_version != mcp_http_protocol_version {
      res.send_json(
        {
          "jsonrpc": "2.0",
          "id": @mcp.request_id_of(message).unwrap_or(Json::null()),
          "error": {
            "code": -32022,
            "message": "Unsupported protocol version",
            "data": {
              "supported": [mcp_http_protocol_version],
              "requested": requested_version,
            },
          },
        },
        status=400,
        headers=private_headers(),
      )
      return
    }
    let claims = {
      "scope": Json(identity.scopes),
      "space_ids": @json.to_json(identity.space_ids),
    }
    let response = server.handle_with(
      message,
      channel=@mcp.Channel::new(
        headers~,
        emit=_ => (),
        gone=fn() { false },
        subject=identity.user.id,
        claims~,
      ),
    )
    match response {
      Some(response) => {
        if message is { "method": String("server/discover"), .. } &&
          response is { "result": Object(result), .. } {
          result["supportedVersions"] = Json([mcp_http_protocol_version])
          // This transport exposes static tools and resources without a stream.
          result["capabilities"] = { "tools": {}, "resources": {} }
        }
        res.send_json(
          response,
          status=mcp_http_status(response),
          headers=private_headers(),
        )
      }
      None => res.send_void(status=202, headers=private_headers())
    }
  })
}
