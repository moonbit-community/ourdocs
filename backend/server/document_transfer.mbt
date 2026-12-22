///|
priv suberror TransferRequestError {
  SessionChanged
  PreviewChanged
}

///|
priv struct ImportAsset {
  id : String
  name : String
  bytes : BytesView
  content_type : String
}

///|
priv struct ImportPlan {
  title : String
  body : @transfer.ImportedDocument
  images : Array[ImportAsset]
}

///|
fn AttachmentService::import_plan(
  self : AttachmentService,
  name : String,
  data : Bytes,
) -> ImportPlan raise {
  let source = @transfer.read_package(name, data[:])
  let assets : Map[String, ImportAsset] = Map([])
  let mut invalid_image = false
  let mut too_large = false
  let body = @transfer.import_markdown(source.markdown, path => {
    guard source.resolve(path) is Some((key, bytes)) else { return None }
    guard bytes.length() <= self.config.max_bytes else {
      too_large = true
      return None
    }
    guard @attachment_storage.image_content_type(bytes) is Some(content_type) else {
      invalid_image = true
      return None
    }
    let asset = match assets.get(key) {
      Some(asset) => asset
      None => {
        let asset : ImportAsset = {
          id: @store.new_import_image_id(),
          name: @transfer.link_filename(key),
          bytes,
          content_type,
        }
        assets[key] = asset
        asset
      }
    }
    Some(@core.ImageAttributes::new(asset.id, ""))
  })
  guard !too_large else { raise @transfer.TooLarge }
  guard !invalid_image else { raise @attachment_storage.UploadInvalid }
  {
    title: @transfer.filename_stem(source.name),
    body,
    images: assets.values().collect(),
  }
}

///|
async fn read_import_file(req : @moonback.Request, limit : Int32) -> Bytes {
  let input = req.body.reader()
  let buffer = @buffer.Buffer()
  while input.read() is Some(chunk) {
    guard chunk.length() <= limit - buffer.length() else {
      raise @transfer.TooLarge
    }
    buffer.write_bytesview(chunk[:])
  }
  buffer.to_bytes()
}

///|
fn transfer_digest(bytes : BytesView) -> String {
  let hash = @crypto.SHA256::new()
  hash.update(bytes)
  @crypto.bytes_to_hex_string(hash.finalize())
}

///|
async fn AttachmentService::stage_import_image(
  self : AttachmentService,
  asset : ImportAsset,
  attempts : Array[String],
) -> @store.ImportImage {
  let path = self.config.temp_root +
    "/" +
    @attachment_storage.new_staging_name()
  let output = self.config.temp_root +
    "/" +
    @attachment_storage.new_staging_name()
  defer {
    @fs.remove(path) catch {
      _ => ()
    }
    @fs.remove(output) catch {
      _ => ()
    }
  }
  {
    let file = @fs.create(path, allow_existing=false, permission=0o600)
    defer file.close()
    file.write(asset.bytes)
  }
  let image = @attachment_storage.decode_image(
    path,
    output,
    self.config.max_bytes,
  )
  let now = @attachment_storage.now_seconds()
  let storage = self.config.default_store
  let original = self.db.track_import_object(asset.id, storage, now)
  attempts.push(original.id)
  let presentation = self.db.track_import_object(asset.id, storage, now)
  attempts.push(presentation.id)
  let store = self.config.store(storage)
  let digest = transfer_digest(asset.bytes)
  store.put(original.object_key, path, asset.bytes.length(), digest)
  store.put(
    presentation.object_key,
    output,
    image.size,
    image.sha256,
    image=true,
  )
  {
    filename: asset.name,
    attachment: {
      attachment_id: asset.id,
      width: image.width,
      height: image.height,
    },
    original: {
      id: original.id,
      storage_id: storage,
      object_key: original.object_key,
      size: asset.bytes.length(),
      sha256: digest,
      content_type: asset.content_type,
    },
    presentation: {
      id: presentation.id,
      storage_id: storage,
      object_key: presentation.object_key,
      size: image.size,
      sha256: image.sha256,
      content_type: "image/png",
    },
  }
}

///|
async fn send_import_preview(
  res : @moonback.Responder,
  plan : ImportPlan,
  digest : String,
) -> Unit {
  let preview = StringBuilder()
  let mut truncated = false
  let mut length = 0
  for leaf in plan.body.document.leaves() {
    let text = match leaf.kind {
      Image(image) =>
        if image.alt.is_empty() {
          "▧"
        } else {
          "▧ " + image.alt
        }
      Divider => "────────"
      _ => leaf.text.replace_all(old="\u2028", new="\n")
    }
    for character in text {
      if length >= 2400 {
        truncated = true
        break
      }
      preview.write_char(character)
      length += 1
    }
    if length >= 2400 {
      truncated = true
      break
    }
    preview.write_char('\n')
    length += 1
  }
  res.send_json(
    {
      "title": Json(plan.title),
      "preview": Json(preview.to_string()),
      "truncated": Json(truncated),
      "image_count": Json(plan.images.length()),
      "digest": Json(digest),
      "warnings": @json.to_json(plan.body.warnings),
    },
    headers=private_headers(),
  )
}

///|
async fn AttachmentService::import_request(
  self : AttachmentService,
  req : @moonback.Request,
  res : @moonback.Responder,
  user : @store.User,
  preview : Bool,
) -> Unit {
  let space = req.params["id"].to_owned()
  let folder = optional_folder_id(
    req.headers.get("X-Ourdocs-Folder").map(raw => Json(raw.to_owned())),
  ) catch {
    _ => raise @store.TransferInvalid
  }
  guard self.db.space(user, space) is Some(_) else {
    raise @store.TransferMissing
  }
  guard req.headers
    .get("X-Ourdocs-Filename")
    .bind(value => @transfer.decode_component(value.to_owned()))
    is Some(name) &&
    !name.is_empty() &&
    name.length() <= 255 else {
    raise @transfer.InvalidFile
  }
  guard self.transfers.try_acquire() else { raise @store.AttachmentBusy }
  defer self.transfers.release()
  let body_limit = if name.to_lower().has_suffix(".zip") {
    @transfer.archive_limit
  } else {
    @transfer.markdown_limit
  }
  let bytes = @async.with_timeout(30000, () => read_import_file(req, body_limit))
  let digest = transfer_digest(bytes[:])
  if preview {
    self.db.check_import_target(user, space, folder)
    guard current_user(self.db, req).map(current => current.id) == Some(user.id) else {
      raise SessionChanged
    }
    send_import_preview(res, self.import_plan(name, bytes), digest)
    return
  }

  guard req.headers.get("X-Ourdocs-Import-Digest") == Some(digest) else {
    raise PreviewChanged
  }
  guard req.headers.get("X-Ourdocs-Import-Request") is Some(request) &&
    req.headers
    .get("X-Ourdocs-Title")
    .bind(value => @transfer.decode_component(value.to_owned()))
    is Some(title) &&
    @store.valid_import_title(title) else {
    raise @store.TransferInvalid
  }
  let request = request.to_owned()
  let (document, created) = self.commit_document_import(
    user,
    space,
    folder,
    title,
    request,
    name,
    bytes,
    digest,
    () => {
      guard current_user(self.db, req).map(current => current.id) ==
        Some(user.id) else {
        raise SessionChanged
      }
    },
  )
  res.send_json(
    created_document_json(self.db, user, document),
    status=if created { 201 } else { 200 },
    headers=private_headers(),
  )
}

///|
async fn AttachmentService::commit_document_import(
  self : AttachmentService,
  user : @store.User,
  space : String,
  folder : String?,
  title : String,
  request : String,
  name : String,
  bytes : Bytes,
  digest : String,
  check_actor : () -> Unit raise,
) -> (@store.Document, Bool) {
  let fingerprint : Json = [
    Json(space),
    Json(folder.unwrap_or("")),
    Json(name),
    Json(digest),
    Json(title.trim().to_owned()),
  ]
  let fingerprint = transfer_digest(@utf8.encode(fingerprint.stringify()))
  check_actor()
  if self.db.find_import(user, space, request, fingerprint) is Some(document) {
    return (document, false)
  }
  self.db.check_import_target(user, space, folder)
  let plan = self.import_plan(name, bytes)
  let attempts = []
  defer (for attempt in attempts {
    self.db.release_attachment_attempt(
      attempt,
      @attachment_storage.now_seconds(),
    ) catch {
      _ => ()
    }
  })
  @async.with_timeout(105000, () => {
    let images = []
    for asset in plan.images {
      images.push(self.stage_import_image(asset, attempts))
    }
    check_actor()
    self.db.publish_import(
      user,
      space,
      folder,
      title,
      request,
      fingerprint,
      plan.body.document,
      images,
      self.config.space_bytes,
      @attachment_storage.now_seconds(),
    )
  })
}

///|
priv struct ExportPlan {
  name : String
  markdown : Bytes
  assets : Array[(String, @store.AttachmentObject)]
  warnings : Array[@transfer.Warning]
  version : String
}

///|
fn export_asset_name(
  name : String,
  index : Int32,
  content_type : String,
) -> String {
  let extension = match content_type {
    "application/octet-stream" => ""
    "image/jpeg" => ".jpg"
    "image/webp" => ".webp"
    _ => ".png"
  }
  let name = @transfer.sanitize_name(name, 120)
  let name = if name.is_empty() {
    if extension.is_empty() {
      "attachment"
    } else {
      "image" + extension
    }
  } else if name.to_lower().has_suffix(extension) ||
    (extension == ".jpg" && name.to_lower().has_suffix(".jpeg")) {
    name
  } else {
    name + extension
  }
  "assets/\{index}/\{name}"
}

///|
fn AttachmentService::export_plan(
  self : AttachmentService,
  user : @store.User,
  id : String,
) -> ExportPlan raise {
  let (document, state) = self.db.export_snapshot(user, id)
  let session = match
    @collab.Session::join(
      client_id=1UL,
      @base64.decode(state.state),
      read_only=true,
    ) {
    Ok(session) => session
    Err(_) => fail("Saved document state could not be projected.")
  }
  defer session.destroy()
  let body = session.view().snapshot.document
  let files = Map([])
  let assets = []
  let now = @attachment_storage.now_seconds()
  for leaf in body.leaves() {
    let attachment = match leaf.kind {
      Image(image) => image.attachment_id
      Attachment(file) => file.attachment_id
      _ => continue
    }
    if files.contains(attachment) {
      continue
    }
    let name = self.db.attachment(user, id, attachment, now).filename catch {
        @store.AttachmentMissing => ""
        error => raise error
      }
    let object = Some(self.db.attachment_content(user, id, attachment, now)) catch {
      @store.AttachmentMissing | @store.AttachmentInactive => None
      error => raise error
    }
    if object is Some(object) {
      let path = export_asset_name(
        name,
        assets.length() + 1,
        object.content_type,
      )
      let link = path
        .split("/")
        .map(part => @transfer.encode_component(part.to_owned()))
        .collect()
        .join("/")
      files[attachment] = (Some(link), name)
      assets.push((path, object))
    } else {
      files[attachment] = (None, name)
    }
  }
  let exported = @transfer.export_markdown(body, id => {
    files.get(id).unwrap_or((None, ""))
  })
  let markdown = @utf8.encode(exported.markdown)
  let bytes = assets
    .iter()
    .fold(init=markdown.length().to_int64(), (total, asset) => {
      total + asset.1.size.to_int64()
    })
  guard markdown.length() <= @transfer.markdown_limit &&
    assets.length() < @transfer.entry_limit &&
    bytes <= @transfer.archive_limit.to_int64() else {
    raise @transfer.TooLarge
  }
  let name = @transfer.sanitize_name(document.title, 120)
  let name = if name.is_empty() { "document" } else { name }
  let version = transfer_digest(
    @utf8.encode(
      "\{document.title_revision}:\{state.revision}:" +
      assets.map(asset => asset.1.id).join(":"),
    ),
  )
  { name, markdown, assets, warnings: exported.warnings, version, }
}

///|
async fn AttachmentService::read_export_asset(
  self : AttachmentService,
  object : @store.AttachmentObject,
) -> Bytes {
  let buffer = @buffer.Buffer()
  self.config
  .store(object.storage_id)
  .read(object.object_key, object.size, reader => {
    while buffer.length() < object.size {
      let remaining = object.size - buffer.length()
      guard reader.read_some(max_len=remaining.min(65536)) is Some(chunk) else {
        raise @attachment_storage.StorageUnavailable
      }
      buffer.write_bytesview(chunk[:])
    }
  })
  let bytes = buffer.to_bytes()
  guard transfer_digest(bytes[:]) == object.sha256 else {
    raise @attachment_storage.StorageUnavailable
  }
  bytes
}

///|
async fn AttachmentService::export_request(
  self : AttachmentService,
  req : @moonback.Request,
  res : @moonback.Responder,
  user : @store.User,
  preview : Bool,
) -> Unit {
  guard self.transfers.try_acquire() else { raise @store.AttachmentBusy }
  defer self.transfers.release()
  let id = req.params["id"].to_owned()
  let plan = self.export_plan(user, id)
  let extension = if plan.assets.is_empty() { ".md" } else { ".zip" }
  let filename = plan.name + extension
  if preview {
    res.send_json(
      {
        "filename": Json(filename),
        "version": Json(plan.version),
        "warnings": @json.to_json(plan.warnings),
      },
      headers=private_headers(),
    )
    return
  }
  if req.headers.get("X-Ourdocs-Export-Version") is Some(expected) &&
    expected != plan.version {
    raise PreviewChanged
  }
  let bytes = if plan.assets.is_empty() {
    plan.markdown
  } else {
    @async.with_timeout(105000, () => {
      let assets = []
      for asset in plan.assets {
        assets.push((asset.0, self.read_export_asset(asset.1)))
      }
      @transfer.write_package(plan.name + ".md", plan.markdown[:], assets)
    })
  }
  guard current_user(self.db, req).map(current => current.id) == Some(user.id) else {
    raise SessionChanged
  }
  guard self.db.document_access(user, id) is Some(_) else {
    raise @store.TransferMissing
  }
  let headers = private_headers()
  headers["Content-Type"] = if extension == ".md" {
    "text/markdown; charset=utf-8"
  } else {
    "application/zip"
  }
  headers["Content-Disposition"] = "attachment; filename=\"document\{extension}\"; filename*=UTF-8''" +
    @transfer.encode_component(filename)
  headers["Content-Length"] = bytes.length().to_string()
  res.respond(headers~).write(bytes)
}

///|
async fn transfer_error(res : @moonback.Responder, error : Error) -> Unit {
  let (status, code) = match error {
    SessionChanged => (401, "session")
    @store.TransferMissing => (404, "access")
    PreviewChanged => (409, "changed")
    @store.TransferConflict => (409, "conflict")
    @store.TransferInvalid => (400, "invalid_title")
    @transfer.InvalidFile => (422, "invalid_file")
    @transfer.InvalidArchive => (422, "invalid_archive")
    @transfer.TooLarge
    | @store.TransferTooLarge
    | @attachment_storage.UploadTooLarge => (413, "too_large")
    @store.AttachmentLimit => (413, "quota")
    @attachment_storage.UploadInvalid => (422, "invalid_image")
    @store.AttachmentBusy => (429, "busy")
    @async.TimeoutError => (408, "timeout")
    _ => (503, "failed")
  }
  let headers = private_headers()
  headers["Connection"] = "close"
  res.send_json({ "code": Json(code) }, status~, headers~)
}

///|
fn AttachmentService::transfer_routes(
  self : AttachmentService,
  ctx : @moonback.ModuleContext,
) -> Unit raise {
  for preview in [true, false] {
    let suffix = if preview { "/preview" } else { "" }
    ctx.post("/api/spaces/:id/import" + suffix, (req, res) => {
      guard req.headers.get("X-Ourdocs-Request") == Some("1") else {
        res.send_json(
          { "code": "access" },
          status=403,
          headers=private_headers(),
        )
        return
      }
      guard current_user(self.db, req) is Some(user) else {
        transfer_error(res, SessionChanged)
        return
      }
      self.import_request(req, res, user, preview) catch {
        error => transfer_error(res, error)
      }
    })
    ctx.get("/api/documents/:id/export" + suffix, (req, res) => {
      guard current_user(self.db, req) is Some(user) else {
        transfer_error(res, SessionChanged)
        return
      }
      self.export_request(req, res, user, preview) catch {
        error => transfer_error(res, error)
      }
    })
  }
}
