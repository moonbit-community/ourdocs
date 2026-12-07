///|
async fn AttachmentService::prepare_image(
  self : AttachmentService,
  req : @moonback.Request,
  user : @store.User,
) -> @store.AttachmentImage {
  let document_id = req.params["id"].to_owned()
  let id = req.params["attachment"].to_owned()
  if self.db.attachment_image(
      user,
      document_id,
      id,
      @attachment_storage.now_seconds(),
    )
    is Some(image) {
    return image
  }
  guard self.uploads.try_acquire() else { raise @store.AttachmentBusy }
  defer self.uploads.release()
  let attempt = self.db.begin_image_upload(
    user,
    document_id,
    id,
    self.config.default_store,
    @attachment_storage.now_seconds(),
  )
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
    self.db.release_attachment_attempt(
      attempt.id,
      @attachment_storage.now_seconds(),
    ) catch {
      _ => ()
    }
  }
  @async.with_timeout(30000, () => {
    let original = self.db.attachment_content(
      user,
      document_id,
      id,
      @attachment_storage.now_seconds(),
    )
    self.config
    .store(original.storage_id)
    .read(original.object_key, original.size, reader => {
      let file = @fs.create(path, allow_existing=false, permission=0o600)
      defer file.close()
      let digest = @crypto.SHA256::new()
      let mut remaining = original.size
      while remaining > 0 {
        guard reader.read_some(
            max_len=if remaining < 65536 { remaining } else { 65536 },
          )
          is Some(chunk) else {
          raise @attachment_storage.UploadInvalid
        }
        digest.update(chunk)
        file.write(chunk)
        remaining -= chunk.length()
      }
      guard @crypto.bytes_to_hex_string(digest.finalize()) == original.sha256 else {
        raise @attachment_storage.UploadInvalid
      }
    })
    let image = @attachment_storage.decode_image(
      path,
      output,
      self.config.max_bytes,
    )
    self.publish_prepared_image(
      req, user, document_id, id, attempt, output, image,
    )
  })
}

///|
async fn AttachmentService::publish_prepared_image(
  self : AttachmentService,
  req : @moonback.Request,
  user : @store.User,
  document_id : String,
  id : String,
  attempt : @store.AttachmentAttempt,
  output : String,
  image : @attachment_storage.DecodedImage,
) -> @store.AttachmentImage {
  self.config
  .store(attempt.storage_id)
  .put(attempt.object_key, output, image.size, image.sha256, image=true)
  guard current_user(self.db, req).map(current => current.id) == Some(user.id) else {
    raise @store.AttachmentMissing
  }
  self.db.complete_image_upload(
    user,
    document_id,
    id,
    attempt,
    image.width,
    image.height,
    image.size,
    image.sha256,
    self.config.space_bytes,
    @attachment_storage.now_seconds(),
  )
}

///|
fn AttachmentService::image_routes(
  self : AttachmentService,
  ctx : @moonback.ModuleContext,
) -> Unit raise {
  ctx.post("/api/documents/:id/attachments/remote-image", (req, res) => {
    guard attachment_user(self.db, req, res, mutation=true, write=true)
      is Some(user) else {
      return
    }
    try {
      guard metadata_body(req, max_size=8192) is Some(body) &&
        body is { "url": String(url), "request_id": String(request_id), .. } else {
        raise @store.AttachmentInvalid
      }
      let image = self.import_remote_image(
        req,
        user,
        url,
        request_id,
        clipboard=body is { "clipboard": True, .. },
      )
      res.send_json(image.to_json(), headers=private_headers())
    } catch {
      error => attachment_error(res, error)
    }
  })
  ctx.post("/api/documents/:id/attachments/:attachment/image", (req, res) => {
    guard attachment_user(self.db, req, res, mutation=true, write=true)
      is Some(user) else {
      return
    }
    try {
      let image = self.prepare_image(req, user)
      res.send_json(image.to_json(), headers=private_headers())
    } catch {
      error => attachment_error(res, error)
    }
  })
  ctx.get("/api/documents/:id/attachments/:attachment/image", (req, res) => {
    guard attachment_user(self.db, req, res) is Some(user) else { return }
    let (_, object) = self.db.image_content(
      user,
      req.params["id"].to_owned(),
      req.params["attachment"].to_owned(),
      @attachment_storage.now_seconds(),
    ) catch {
      error => {
        attachment_error(res, error)
        return
      }
    }
    let etag = "\"\{object.sha256}\""
    let headers = private_headers()
    headers["Cache-Control"] = "private, no-cache"
    headers["ETag"] = etag
    headers["Vary"] = "Cookie"
    if req.headers.get("If-None-Match") is Some(condition) &&
      condition
      .split(",")
      .iter()
      .any(tag => {
        let tag = tag.trim()
        tag == "*" || tag == etag || tag == "W/" + etag
      }) {
      res.respond(status=304, headers~) |> ignore
      return
    }
    self.content(res, object, image=true, image_headers=headers)
  })
}
