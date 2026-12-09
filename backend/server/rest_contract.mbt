///|
priv struct RestContract {
  name : String
  summary : String
  parameters : Array[Json]
  body : Json?
  success : Json
  statuses : Array[String]
}

///|
trait RestOperation {
  fn contract() -> RestContract
}

///|
impl[Operation : RestOperation] @tyroute.ToSchema for RestRequest[Operation] with fn to_schema(
  ctx,
) {
  let contract = Operation::contract()
  ctx.ref(
    "#/components/securitySchemes/OurdocsBearer",
    (@tyroute.Tag : @tyroute.Tag[RestBearerScheme]),
  )
  |> ignore
  let out : Map[String, Json] = {
    "operationId": Json(contract.name),
    "summary": Json(contract.summary),
    "security": [{ "OurdocsBearer": [] }],
    "parameters": Json(contract.parameters),
  }
  if contract.body is Some(body) {
    out["requestBody"] = {
      "required": true,
      "content": { "application/json": { "schema": body } },
    }
  }
  Json(out)
}

///|
impl[Operation : RestOperation] @tyroute.ToSchema for RestReply[Operation] with fn to_schema(
  _ctx,
) {
  let contract = Operation::contract()
  let out : Map[String, Json] = {
    "401": rest_schema_response(
      "A valid Bearer token is required", api_error_schema,
    ),
    "500": rest_schema_response("Service error", api_error_schema),
  }
  for status in contract.statuses {
    let description = match status {
      "200" => "Success"
      "201" => "Document created"
      "400" => "Invalid input"
      "403" => "The token does not authorize the operation"
      "404" => "Resource is missing or inaccessible"
      "409" => "Body revision or idempotency conflict"
      "413" => "Request or document exceeds its size limit"
      "415" => "The request requires application/json"
      _ => "Request failed"
    }
    let schema = if status == "200" || status == "201" {
      contract.success
    } else {
      api_error_schema
    }
    out[status] = rest_schema_response(description, schema)
  }
  Json(out)
}

///|
fn rest_schema_response(description : String, schema : Json) -> Json {
  {
    "description": Json(description),
    "content": { "application/json": { "schema": schema } },
  }
}

///|
#warnings("-struct_never_constructed")
priv struct RestBearerScheme {}

///|
impl @tyroute.ToSchema for RestBearerScheme with fn to_schema(_ctx) {
  { "type": "http", "scheme": "bearer", "bearerFormat": "Ourdocs token" }
}

///|
fn rest_object(
  properties : Map[String, Json],
  required~ : Array[String] = properties.keys().to_array(),
) -> Json {
  {
    "type": "object",
    "properties": Json(properties),
    "required": Json(required),
  }
}

///|
fn rest_array(items : Json) -> Json {
  { "type": "array", "items": items }
}

///|
fn rest_path(name : String) -> Json {
  {
    "name": Json(name),
    "in": "path",
    "required": true,
    "schema": { "type": "string", "minLength": 1, "maxLength": 256 },
  }
}

///|
let api_text : Json = { "type": "string" }

///|
let api_optional_text : Json = { "type": ["string", "null"] }

///|
let api_bool : Json = { "type": "boolean" }

///|
let api_revision : Json = {
  "type": "integer",
  "minimum": 1,
  "maximum": 2147483647,
}

///|
let api_request_id : Json = {
  "type": "string",
  "pattern": "^[0-9a-f]{32}$",
  "description": "Reuse this ID with identical input when retrying a write.",
}

///|
let api_warnings : Json = rest_array(
  rest_object({ "code": api_text, "detail": api_text }),
)

///|
let api_error_schema : Json = rest_object({
  "error": rest_object(
    { "code": api_text, "message": api_text, "body_revision": api_revision },
    required=["code", "message"],
  ),
})

///|
#warnings("-struct_never_constructed")
priv struct ListSpaces {}

///|
impl RestOperation for ListSpaces with fn contract() {
  {
    name: "listSpaces",
    summary: "List spaces available to the token",
    parameters: [],
    body: None,
    success: rest_object({
      "spaces": rest_array(
        rest_object({
          "space": rest_object({
            "id": api_text,
            "name": api_text,
            "description": api_text,
          }),
          "role": api_text,
          "personal": api_bool,
          "icon": api_text,
          "color": api_text,
        }),
      ),
    }),
    statuses: ["200"],
  }
}

///|
#warnings("-struct_never_constructed")
priv struct SearchDocuments {}

///|
impl RestOperation for SearchDocuments with fn contract() {
  {
    name: "searchDocuments",
    summary: "Search document titles and text blocks in a space",
    parameters: [
      rest_path("space_id"),
      {
        "name": "query",
        "in": "query",
        "required": true,
        "schema": { "type": "string", "minLength": 1, "maxLength": 256 },
      },
      { "name": "cursor", "in": "query", "schema": api_text },
      {
        "name": "limit",
        "in": "query",
        "schema": {
          "type": "integer",
          "minimum": 1,
          "maximum": 50,
          "default": 20,
        },
      },
    ],
    body: None,
    success: rest_object(
      {
        "results": rest_array(
          rest_object(
            {
              "document_id": api_text,
              "title": api_text,
              "url": api_text,
              "updated_at": api_text,
              "matched_in": { "enum": ["title", "body"] },
              "block_id": api_optional_text,
              "snippet": api_text,
              "body_revision": api_revision,
              "title_revision": api_revision,
            },
            required=[
              "document_id", "title", "url", "updated_at", "matched_in", "snippet",
              "body_revision", "title_revision",
            ],
          ),
        ),
        "next_cursor": api_optional_text,
        "has_more": api_bool,
      },
      required=["results", "has_more"],
    ),
    statuses: ["200", "400", "403"],
  }
}

///|
#warnings("-struct_never_constructed")
priv struct ReadDocument {}

///|
impl RestOperation for ReadDocument with fn contract() {
  {
    name: "readDocument",
    summary: "Read a document as Markdown with its revisions",
    parameters: [rest_path("document_id")],
    body: None,
    success: rest_object({
      "document": rest_object({
        "document_id": api_text,
        "space_id": api_text,
        "title": api_text,
        "updated_at": api_text,
        "title_revision": api_revision,
      }),
      "markdown": api_text,
      "warnings": api_warnings,
      "body_revision": api_revision,
      "title_revision": api_revision,
    }),
    statuses: ["200", "400", "404"],
  }
}

///|
#warnings("-struct_never_constructed")
priv struct CreateDocument {}

///|
impl RestOperation for CreateDocument with fn contract() {
  {
    name: "createDocument",
    summary: "Create a Markdown document in a space or folder",
    parameters: [rest_path("space_id")],
    body: Some(
      rest_object(
        {
          "title": { "type": "string", "minLength": 1, "maxLength": 200 },
          "markdown": api_text,
          "folder_id": api_optional_text,
          "request_id": api_request_id,
        },
        required=["title", "markdown", "request_id"],
      ),
    ),
    success: rest_object({
      "document": rest_object({
        "id": api_text,
        "space_id": api_text,
        "title": api_text,
        "summary": api_text,
        "author": api_text,
        "author_id": api_text,
        "updated_at": api_text,
        "title_revision": api_revision,
      }),
      "created": api_bool,
      "warnings": api_warnings,
    }),
    statuses: ["200", "201", "400", "403", "404", "409", "413", "415"],
  }
}

///|
#warnings("-struct_never_constructed")
priv struct AppendDocument {}

///|
impl RestOperation for AppendDocument with fn contract() {
  {
    name: "appendDocument",
    summary: "Append Markdown to the expected body revision",
    parameters: [rest_path("document_id")],
    body: Some(
      rest_object({
        "markdown": { "type": "string", "minLength": 1 },
        "expected_revision": api_revision,
        "request_id": api_request_id,
      }),
    ),
    success: rest_object({
      "document_id": api_text,
      "body_revision": api_revision,
      "updated_at": api_text,
      "warnings": api_warnings,
    }),
    statuses: ["200", "400", "403", "404", "409", "413", "415"],
  }
}

///|
fn rest_reference_page(document : Json) -> @moonback.Html {
  let markup =
    #|<!DOCTYPE html>
    #|<html lang="en">
    #|<head>
    #|<meta charset="utf-8">
    #|<meta name="viewport" content="width=device-width, initial-scale=1.0">
    #|<title>Ourdocs REST API v1</title>
    #|<style>
    #|:root { color-scheme: light dark; font-family: system-ui, sans-serif; }
    #|body { max-width: 48rem; margin: 3rem auto; padding: 0 1.25rem; line-height: 1.5; }
    #|details { border-block-start: 1px solid GrayText; padding-block: 1rem; }
    #|summary { cursor: pointer; overflow-wrap: anywhere; }
    #|pre { max-height: 24rem; overflow: auto; padding: 1rem; background: ButtonFace; color: ButtonText; }
    #|</style>
    #|</head>
    #|<body>
    #|<main>
    #|<h1>Ourdocs REST API v1</h1>
    #|<p>Send a space-scoped token as <code>Authorization: Bearer TOKEN</code>. Document writes require a token with write access.</p>
    #|<p><a href="/api/v1/openapi.json">Download the OpenAPI description</a></p>
    #|<h2>Endpoints</h2>
  let header = @moonback.Html::raw(markup)
  @moonback.Html(b => {
    b <+ "\{header}"
    if document is { "paths": Object(paths), .. } {
      for path, item in paths {
        guard item is Object(operations) else { continue }
        for verb, operation in operations {
          guard operation is { "summary": String(summary), .. } else {
            continue
          }
          let endpoint = verb.to_upper() + " " + path
          let contract = operation.stringify(indent=2)
          b <+
            "<details><summary><code>\{endpoint}</code> — \{summary}</summary>"
          b <+
            "<pre role=\"region\" aria-label=\"\{endpoint} OpenAPI contract\" tabindex=\"0\"><code>\{contract}</code></pre></details>"
        }
      }
    }
    b <+ "</main></body></html>"
  })
}
