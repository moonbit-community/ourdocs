///|
struct RestContext {
  db : @store.Store
  rooms : Rooms
}

///|
#warnings("-unused_type_variable")
struct RestRequest[Operation](@tyroute.Request)

///|
impl[Operation] @tyroute.FromRequest for RestRequest[Operation] with fn from_request(
  request,
) {
  RestRequest(request)
}

///|
#warnings("-unused_type_variable")
struct RestReply[Operation] {
  status : Int32
  body : Json
}

///|
impl[Operation] @tyroute.ToResponse for RestReply[Operation] with fn to_response(
  self,
) {
  let headers = private_headers()
  headers["Content-Type"] = "application/json"
  if self.status == 401 {
    headers["WWW-Authenticate"] = "Bearer realm=\"Ourdocs\""
  }
  @tyroute.Response(status=self.status, headers~, body=self.body)
}

///|
suberror RestError {
  Unauthenticated
  ReadOnly
  SpaceScope
  InvalidRequest(String)
  NotFound
  RevisionConflict(Int32)
  BodyTooLarge
  UnsupportedMedia
}

///|
async fn[Operation] rest_run(
  action : async () -> (Int32, Json),
) -> RestReply[Operation] {
  let (status, body) = action() catch {
    error => {
      let (status, code, message) = match error {
        Unauthenticated =>
          (401, "unauthorized", "A valid Ourdocs Bearer token is required.")
        ReadOnly =>
          (403, "read_only", "This token does not allow document writes.")
        SpaceScope =>
          (403, "space_scope", "This token is not allowed to use this space.")
        NotFound | @store.TransferMissing =>
          (404, "not_found", "Resource not found or access denied.")
        @store.TransferConflict | @store.McpRequestConflict =>
          (
            409, "idempotency_conflict", "This request ID was already used with different input.",
          )
        RevisionConflict(_) =>
          (
            409, "revision_conflict", "Read the document again and retry with its latest revision and a new request ID.",
          )
        UnsupportedMedia =>
          (
            415, "unsupported_media_type", "Send the request body as application/json.",
          )
        BodyTooLarge | @transfer.TooLarge | @store.TransferTooLarge =>
          (413, "too_large", "The request or document exceeds the size limit.")
        InvalidRequest(message) => (400, "invalid_request", message)
        @transfer.InvalidFile | @store.TransferInvalid =>
          (400, "invalid_request", "Check the title, Markdown, and request ID.")
        @store.AccountError::Invalid(_) =>
          (400, "invalid_request", "The query or cursor is invalid.")
        _ => (500, "internal_error", "The service is temporarily unavailable.")
      }
      let detail : Map[String, Json] = {
        "code": Json(code),
        "message": Json(message),
      }
      if error is RevisionConflict(revision) {
        detail["body_revision"] = Json(revision)
      }
      return { status, body: { "error": Json(detail) }, }
    }
  }
  { status, body, }
}

///|
fn rest_auth(
  context : RestContext,
  request : @tyroute.Request,
  write~ : Bool = false,
) -> @store.McpIdentity raise {
  guard request
    .headers()
    .get("authorization")
    .bind(value => parse_bearer(value.to_owned()))
    is Some(token) &&
    context.db.mcp_identity(token) is Some(identity) &&
    identity.can_read() else {
    raise Unauthenticated
  }
  guard !write || identity.can_write() else { raise ReadOnly }
  identity
}

///|
fn rest_id(request : @tyroute.Request, name : String) -> String raise {
  guard request.params().get(name) is Some(segment) && segment.length() <= 3072 else {
    raise InvalidRequest("Invalid resource ID.")
  }
  let value = @utf8.decode(@percent.decode(segment)) catch {
    _ => raise InvalidRequest("Invalid resource ID.")
  }
  guard !value.is_empty() && value.length() <= 256 && !value.contains("\u0000") else {
    raise InvalidRequest("Invalid resource ID.")
  }
  value
}

///|
let rest_body_limit : Int32 = 4 * 1024 * 1024

///|
async fn rest_write(
  context : RestContext,
  request : @tyroute.Request,
) -> (@store.McpIdentity, Json) {
  rest_auth(context, request, write=true) |> ignore
  guard request
    .headers()
    .get("content-type")
    .bind(value => value.split(";").next().map(media => media.trim().to_lower())) ==
    Some("application/json") else {
    raise UnsupportedMedia
  }
  let reader = request.body().reader()
  let buffer = @buffer.Buffer()
  while reader.read() is Some(chunk) {
    if chunk.length() > rest_body_limit - buffer.length() {
      raise BodyTooLarge
    }
    buffer.write_bytesview(chunk[:])
  }
  let body = @json.parse(@utf8.decode(buffer.to_bytes())) catch {
    _ => raise InvalidRequest("The request body is not valid JSON.")
  }
  // The token and its space membership can change while reading the body.
  (rest_auth(context, request, write=true), body)
}

///|
async fn rest_list_spaces(
  context : RestContext,
  input : RestRequest[ListSpaces],
) -> RestReply[ListSpaces] {
  rest_run(() => {
    let identity = rest_auth(context, input.0)
    let spaces = context.db
      .spaces(identity.user)
      .filter(space => identity.allows_space(space.space.id))
    (200, { "spaces": @json.to_json(spaces) })
  })
}

///|
async fn rest_search_documents(
  context : RestContext,
  input : RestRequest[SearchDocuments],
) -> RestReply[SearchDocuments] {
  rest_run(() => {
    let request = input.0
    let identity = rest_auth(context, request)
    let space = rest_id(request, "space_id")
    guard identity.allows_space(space) else { raise SpaceScope }
    let params = request.query()
    guard params.get("query") is Some(query) &&
      params.get_all("query").length() == 1 &&
      params.get_all("cursor").length() <= 1 &&
      params.get_all("limit").length() <= 1 else {
      raise InvalidRequest("Provide one query, with optional cursor and limit.")
    }
    let limit = match params.get("limit") {
      None => 20
      Some(value) =>
        @string.parse_int(value) catch {
          _ =>
            raise InvalidRequest(
              "The limit must be an integer from 1 through 50.",
            )
        }
    }
    guard limit >= 1 && limit <= 50 else {
      raise InvalidRequest("The limit must be an integer from 1 through 50.")
    }
    let page = context.db.search_documents_for_mcp(
      identity.user,
      space,
      query,
      params.get("cursor"),
      limit,
    )
    (200, @json.to_json(page))
  })
}

///|
async fn rest_read_document(
  context : RestContext,
  input : RestRequest[ReadDocument],
) -> RestReply[ReadDocument] {
  rest_run(() => {
    let request = input.0
    let identity = rest_auth(context, request)
    let id = rest_id(request, "document_id")
    guard context.db.document_for_mcp(identity, id) is Some(_) &&
      context.db.read_document_for_mcp(identity.user, id) is Some(document) else {
      raise NotFound
    }
    (200, document)
  })
}

///|
async fn rest_create_document(
  context : RestContext,
  input : RestRequest[CreateDocument],
) -> RestReply[CreateDocument] {
  rest_run(() => {
    let request = input.0
    let (identity, body) = rest_write(context, request)
    let space = rest_id(request, "space_id")
    guard identity.allows_space(space) else { raise SpaceScope }
    guard body
      is {
        "title": String(title),
        "markdown": String(markdown),
        "request_id": String(request_id),
        ..
      } else {
      raise InvalidRequest("Provide title, markdown, and request_id strings.")
    }
    let folder = match body {
      { "folder_id": String(value), .. } => Some(value)
      { "folder_id": Null, .. } => None
      { "folder_id": _, .. } =>
        raise InvalidRequest("folder_id must be a string or null.")
      _ => None
    }
    guard !(folder is Some(value) &&
      (value.is_empty() || value.length() > 256 || value.contains("\u0000"))) else {
      raise InvalidRequest("Invalid folder ID.")
    }
    let (document, created, warnings) = context.db.create_document_for_mcp(
      identity.user,
      space,
      folder,
      title,
      markdown,
      request_id,
    )
    (
      if created {
        201
      } else {
        200
      },
      {
        "document": document.to_json(),
        "created": Json(created),
        "warnings": @json.to_json(warnings),
      },
    )
  })
}

///|
async fn rest_append_document(
  context : RestContext,
  input : RestRequest[AppendDocument],
) -> RestReply[AppendDocument] {
  rest_run(() => {
    let request = input.0
    let (identity, body) = rest_write(context, request)
    let id = rest_id(request, "document_id")
    guard context.db.document_for_mcp(identity, id) is Some(_) else {
      raise NotFound
    }
    guard body
      is {
        "markdown": String(markdown),
        "request_id": String(request_id),
        "expected_revision": Number(revision, ..),
        ..
      } &&
      revision >= 1.0 &&
      revision <= 2147483647.0 &&
      revision.to_int().to_double() == revision else {
      raise InvalidRequest(
        "Provide markdown, request_id, and a positive integer expected_revision.",
      )
    }
    let (result, warnings) = context.db.append_document_for_mcp(
      identity.user,
      id,
      markdown,
      revision.to_int(),
      request_id,
    )
    match result {
      @store.Saved(state) => {
        context.rooms.publish(context.db, id, state)
        (
          200,
          {
            "document_id": Json(id),
            "body_revision": Json(state.revision),
            "updated_at": Json(state.updated_at),
            "warnings": @json.to_json(warnings),
          },
        )
      }
      @store.Conflict(state) => raise RevisionConflict(state.revision)
      @store.Missing => raise NotFound
      @store.Invalid =>
        raise InvalidRequest("Check the Markdown and request ID.")
      @store.TooLarge => raise BodyTooLarge
    }
  })
}

///|
async fn register_rest_api(
  ctx : @moonback.ModuleContext,
  db : @store.Store,
  rooms : Rooms,
) -> Unit {
  let context = RestContext::{ db, rooms, }
  let router = @tyroute.Router()
  router.get(
    "/api/v1/spaces",
    rest_list_spaces,
    context,
    schema=@tyroute.inferred(),
  )
  router.get(
    "/api/v1/spaces/:space_id/documents",
    rest_search_documents,
    context,
    schema=@tyroute.inferred(),
  )
  router.get(
    "/api/v1/documents/:document_id",
    rest_read_document,
    context,
    schema=@tyroute.inferred(),
  )
  router.post(
    "/api/v1/spaces/:space_id/documents",
    rest_create_document,
    context,
    schema=@tyroute.inferred(),
  )
  router.post(
    "/api/v1/documents/:document_id/append",
    rest_append_document,
    context,
    schema=@tyroute.inferred(),
  )
  let document = router.generate_openapi(
    title="Ourdocs REST API",
    version="1.0.0",
  )
  ctx.use_(router)
  ctx.get("/api/v1/openapi.json", (_req, res) => res.send_json(document))
  let page = rest_reference_page(document)
  ctx.get("/api/v1/docs", (_req, res) => {
    res.send_html(page, headers=private_headers())
  })
}
