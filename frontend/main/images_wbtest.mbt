///|
test "image format follows file bytes rather than the filename or browser MIME hint" {
  assert_eq(
    image_content_type([137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13]),
    Some("image/png"),
  )
  assert_eq(image_content_type([255, 216, 255, 224]), Some("image/jpeg"))
  assert_eq(
    image_content_type([82, 73, 70, 70, 42, 0, 0, 0, 87, 69, 66, 80]),
    Some("image/webp"),
  )
  assert_eq(image_content_type([]), None)
  assert_eq(image_content_type([137, 80, 78, 71]), None)
  assert_eq(
    image_content_type([82, 73, 70, 70, 0, 0, 0, 0, 87, 65, 86, 69]),
    None,
  )
  assert_eq(image_content_type([60, 115, 118, 103, 62]), None)
}

///|
test "image access responses accept partial failures and numeric expiration" {
  let raw : Json = {
    "attachments": {
      "ready": {
        "attachment_id": "ready",
        "access": {
          "url": "/api/documents/welcome/attachments/ready/image",
          "expires_at": Json::null(),
          "refresh_after": Json::null(),
          "server_time": 123.0,
        },
        "image": { "attachment_id": "ready", "width": 1, "height": 1 },
      },
      "pending": {
        "attachment_id": "pending",
        "error": { "status": 409, "message": "pending" },
      },
    },
  }
  let parsed : ImageAccessBatch = @json.from_json(raw)
  assert_eq(
    parsed.attachments.get("ready").unwrap().access.unwrap().url,
    "/api/documents/welcome/attachments/ready/image",
  )
  assert_true(parsed.attachments.get("pending").unwrap().access is None)
}

///|
test "signed image access timestamps are read as numeric server values" {
  let access : ImageAccess = @json.from_json({
    "url": "https://cdn.example.com/image",
    "server_time": 1000.0,
    "expires_at": 1120.0,
    "refresh_after": 1060.0,
  })
  assert_eq(access.expires_at.bind(image_json_number), Some(1120.0))
  assert_eq(access.refresh_after.bind(image_json_number), Some(1060.0))
  assert_true(image_json_number(Json::null()) is None)
}

///|
test "image URLs reject active and unrelated same-origin resources" {
  assert_true(safe_image_url("/api/documents/doc/attachments/att/image"))
  assert_true(
    safe_image_url("https://assets.example.com/private/image?signature=abc"),
  )
  assert_false(safe_image_url("javascript:alert(1)"))
  assert_false(safe_image_url("//untrusted.example.com/image"))
  assert_false(safe_image_url("data:image/svg+xml,<svg>"))
  assert_false(safe_image_url("/api/me"))
}

///|
test "image instance display is isolated across duplicate blocks and attachment replacements" {
  let first : @core.ImageAttributes = {
    attachment_id: "att-" + "a".repeat(32),
    alt: "First",
    width_percent: 100,
    dimensions: None,
  }
  let second : @core.ImageAttributes = {
    attachment_id: "att-" + "b".repeat(32),
    alt: "Second",
    width_percent: 100,
    dimensions: None,
  }
  let session = @collab.Session::new(client_id=901UL, initial={
    blocks: [Text("p", Image(first), []), Text("copy", Image(first), [])],
  }).unwrap()
  defer session.destroy()
  let sources : Map[String, @browser.ImageDisplay] = Map([])
  sources[first.attachment_id] = {
    url: "https://cdn.example.com/new",
    status: "loading",
    downloading: false,
    progress: -1,
    width: 20,
    height: 10,
  }
  sources["block:p:" + first.attachment_id] = {
    url: "https://cdn.example.com/decoded",
    status: "ready",
    downloading: false,
    progress: -1,
    width: 20,
    height: 10,
  }
  sources["block:copy:" + first.attachment_id] = {
    url: "https://cdn.example.com/new",
    status: "failed",
    downloading: false,
    progress: -1,
    width: 20,
    height: 10,
  }
  let images : Images = {
    session,
    document_id: "doc",
    owner: "alice",
    sources,
    jobs: Map([]),
    cache: Map([]),
    editor_id: "",
    notice: "",
    access_started: 0,
    access_busy: false,
    disposed: false,
    viewer_id: "test-viewer",
    viewer: ImageViewer::empty(),
    downloads: Set([]),
    previews: Map([]),
  }
  assert_eq(images.image_display("p", first.attachment_id).status, "ready")
  assert_eq(images.image_display("copy", first.attachment_id).status, "failed")
  assert_eq(images.image_display("p", second.attachment_id).url, "")
  assert_eq(images.image_attachment("p"), Some(first.attachment_id))
  session.dispatch(Select(0, 1))
  session.dispatch(SetKind(Paragraph))
  session.dispatch(InsertImage(second))
  assert_eq(images.image_attachment("p"), Some(second.attachment_id))
  assert_eq(images.image_display("p", second.attachment_id).url, "")
  assert_eq(
    images.image_display("copy", first.attachment_id).url,
    "https://cdn.example.com/new",
  )
}

///|
test "stale access and metadata responses cannot replace local upload or retry state" {
  let id = "att-" + "c".repeat(32)
  let attrs : @core.ImageAttributes = {
    attachment_id: id,
    alt: "Local image",
    width_percent: 100,
    dimensions: None,
  }
  let session = @collab.Session::new(client_id=902UL, initial={
    blocks: [Text("image", Image(attrs), [])],
  }).unwrap()
  defer session.destroy()
  let images : Images = {
    session,
    document_id: "doc",
    owner: "alice",
    sources: Map([]),
    jobs: Map([]),
    cache: Map([]),
    editor_id: "",
    notice: "",
    access_started: 0,
    access_busy: true,
    disposed: false,
    viewer_id: "test-viewer",
    viewer: ImageViewer::empty(),
    downloads: Set([]),
    previews: Map([]),
  }
  images.jobs[id] = {
    file: empty_image_file(),
    info: {
      name: "local.png",
      size: 1,
      prefix: [],
      dimensions: { width: 20, height: 10, },
    },
    request_id: "request",
    placement: AfterBlock("image"),
    previous_text: "",
    remaining: [],
    busy: true,
  }
  let emit : @rabbita.Emit[ImageMsg] = @cmd.Emit(_ => @rabbita.none)
  for status in ["uploading", "failed"] {
    images.sources[id] = {
      ..@browser.ImageDisplay::empty(),
      url: "blob:local-preview",
      status,
    }
    images.update(
      AccessImages([id], { status: 503, data: Json::null(), }),
      emit,
    )
    |> ignore
    assert_eq(images.sources[id].status, status)
    assert_eq(images.sources[id].url, "blob:local-preview")
    images.update(MetadataImage(id, { status: 404, data: Json::null(), }), emit)
    |> ignore
    assert_eq(images.sources[id].status, status)
    assert_eq(images.jobs[id].busy, true)
  }
}
