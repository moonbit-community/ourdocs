///|
struct AttachmentService {
  db : @store.Store
  config : @attachment_storage.Config
  uploads : @async.Semaphore
  office_previews : @async.Semaphore
  transfers : @async.Semaphore
}

///|
async fn AttachmentService::new(
  db : @store.Store,
  db_path : String,
) -> AttachmentService {
  let config = @attachment_storage.Config::load(db_path) catch {
    @attachment_storage.InvalidStorageConfig(message) => fail(message)
    error => raise error
  }
  let identities : Map[String, String] = Map([])
  for id, store in config.stores {
    identities[id] = store.identity()
  }
  db.configure_attachment_stores(identities)
  let service : AttachmentService = {
    db,
    config,
    uploads: @async.Semaphore(4),
    office_previews: @async.Semaphore(2),
    transfers: @async.Semaphore(2),
  }
  config.clean_staging(@attachment_storage.now_seconds())
  service
}

///|
async fn AttachmentService::clean(self : AttachmentService) -> Unit {
  let now = @attachment_storage.now_seconds()
  self.config.clean_staging(now)
  // Give every store its own bounded share, even when a failed store has
  // enough old attempts to fill the entire query batch.
  let budget = 30000L / self.config.stores.length().to_int64()
  for id, store in self.config.stores {
    let deadline = @async.now() + budget
    for attempt in self.db.expired_attachment_attempts(now, storage_id=id) {
      let remaining = deadline - @async.now()
      if remaining <= 0L {
        break
      }
      try {
        @async.with_timeout(
          if remaining < 5000L {
            remaining.to_int()
          } else {
            5000
          },
          () => store.delete(attempt.object_key),
        )
        self.db.forget_attachment_attempt(attempt.id)
      } catch {
        _ => break
      }
    }
  }
}

///|
fn AttachmentService::limits(
  self : AttachmentService,
) -> @store.AttachmentLimits {
  {
    max_bytes: self.config.max_bytes,
    pending_per_user: self.config.pending_per_user,
    space_bytes: self.config.space_bytes,
    reservation_seconds: self.config.reservation_seconds,
    upload_lease_seconds: self.config.upload_timeout_seconds + 60,
  }
}

///|
fn attachment_failure(error : Error) -> (Int32, String) {
  match error {
    @store.AttachmentMissing => (404, "Attachment not found or access denied.")
    @store.AttachmentInvalid => (400, "Invalid attachment metadata.")
    @store.AttachmentConflict =>
      (409, "The attachment request conflicts with an existing attachment.")
    @store.AttachmentLimit =>
      (413, "The attachment size or storage quota is exceeded.")
    @store.AttachmentInactive =>
      (409, "The attachment upload is no longer active.")
    @store.AttachmentBusy =>
      (409, "An upload is already in progress. Retry after it finishes.")
    @attachment_storage.UploadTooLarge =>
      (413, "The upload exceeds its reserved size.")
    @attachment_storage.UploadInvalid =>
      (422, "The upload does not match its reserved size, digest or file type.")
    @attachment_storage.RemoteImageUnavailable =>
      (422, "The remote image is unavailable.")
    @async.TimeoutError =>
      (408, "The attachment operation timed out. Retry the request.")
    _ =>
      (503, "Attachment storage is temporarily unavailable. Please try again.")
  }
}

///|
async fn attachment_error(res : @moonback.Responder, error : Error) -> Unit {
  let (status, message) = attachment_failure(error)
  let headers = private_headers()
  headers["Connection"] = "close"
  res.send_json({ "message": Json(message) }, status~, headers~)
}

///|
async fn attachment_user(
  db : @store.Store,
  req : @moonback.Request,
  res : @moonback.Responder,
  mutation~ : Bool = false,
  write~ : Bool = false,
) -> @store.User? {
  if mutation && req.headers.get("X-Ourdocs-Request") != Some("1") {
    res.send_json(
      { "message": "Invalid request source." },
      status=403,
      headers=private_headers(),
    )
    return None
  }
  guard current_user(db, req) is Some(user) else {
    res.send_json(
      { "message": "Sign in to continue." },
      status=401,
      headers=private_headers(),
    )
    return None
  }
  guard db.document_access(user, req.params["id"].to_owned()) is Some(access) else {
    res.send_json(
      { "message": "Document not found or access denied." },
      status=404,
      headers=private_headers(),
    )
    return None
  }
  if write && !access.can_edit {
    account_error(res, @store.AccountError::Forbidden)
    return None
  }
  Some(user)
}

///|
#derive(@json.FromJson)
priv struct AttachmentReservation {
  request_id : String
  filename : String
  size : Int32
  sha256 : String
  content_type : String
  clipboard : Bool?
}

///|
#derive(@json.FromJson)
priv struct AttachmentAccessRequest {
  attachment_ids : Array[String]
  representation : String?
}

///|
async fn AttachmentService::upload(
  self : AttachmentService,
  req : @moonback.Request,
  res : @moonback.Responder,
  user : @store.User,
) -> Unit {
  let document_id = req.params["id"].to_owned()
  let id = req.params["attachment"].to_owned()
  let attachment = self.db.attachment_upload(
    user,
    document_id,
    id,
    @attachment_storage.now_seconds(),
  )
  if req.headers.get("Content-Length") is Some(raw) {
    let declared = @string.parse_int64(raw) catch {
      _ => raise @attachment_storage.UploadInvalid
    }
    guard declared == attachment.size.to_int64() else {
      raise @attachment_storage.UploadInvalid
    }
  }
  // Bound disk usage and active readers globally; do not queue unbounded uploads.
  guard self.uploads.try_acquire() else {
    res.send_json(
      { "message": "Uploads are busy. Please retry shortly." },
      status=429,
      headers=private_headers(),
    )
    return
  }
  defer self.uploads.release()
  let attempt = if attachment.status == "pending" {
    Some(
      self.db.begin_attachment_upload(
        user,
        document_id,
        id,
        self.config.default_store,
        self.limits().upload_lease_seconds,
        @attachment_storage.now_seconds(),
      ),
    )
  } else {
    None
  }
  let path = self.config.temp_root +
    "/" +
    @attachment_storage.new_staging_name()
  defer {
    @fs.remove(path) catch {
      _ => ()
    }
    if attempt is Some(attempt) {
      self.db.release_attachment_attempt(
        attempt.id,
        @attachment_storage.now_seconds(),
      ) catch {
        _ => ()
      }
    }
  }
  let result = @async.with_timeout(self.config.upload_timeout_seconds * 1000, () => {
    @attachment_storage.receive(
      req.body.reader(),
      path,
      attachment.size,
      attachment.size,
      attachment.sha256,
      attachment.content_type,
    )
    if attempt is Some(attempt) {
      let store = self.config.store(attempt.storage_id)
      store.put(attempt.object_key, path, attachment.size, attachment.sha256)
    }
    // Session revocation during I/O must be observed as well as membership loss.
    guard current_user(self.db, req).map(current => current.id) == Some(user.id) else {
      raise @store.AttachmentMissing
    }
    match attempt {
      Some(attempt) =>
        self.db.complete_attachment_upload(
          user,
          document_id,
          attempt,
          @attachment_storage.now_seconds(),
        )
      None =>
        self.db.attachment_upload(
          user,
          document_id,
          id,
          @attachment_storage.now_seconds(),
        )
    }
  })
  res.send_json(result.to_json(), headers=private_headers())
}

///|
async fn AttachmentService::content(
  self : AttachmentService,
  res : @moonback.Responder,
  object : @store.AttachmentObject,
  origin~ : Bool = false,
  image~ : Bool = false,
  image_headers? : Map[String, String],
) -> Unit {
  let store = self.config.store(object.storage_id)
  store.read(object.object_key, object.size, reader => {
    let headers = image_headers.unwrap_or_else(private_headers)
    headers["Content-Type"] = if image {
      "image/png"
    } else {
      "application/octet-stream"
    }
    headers["Content-Disposition"] = if image { "inline" } else { "attachment" }
    headers["Content-Length"] = object.size.to_string()
    headers["Content-Security-Policy"] = "default-src 'none'; sandbox"
    if origin {
      headers["Cache-Control"] = "public, max-age=31536000, immutable"
    }
    let writer = res.respond(headers~)
    let mut remaining = object.size
    while remaining > 0 {
      let chunk = reader.read_some(
        max_len=if remaining < 65536 { remaining } else { 65536 },
      )
      guard chunk is Some(chunk) else {
        fail("Attachment content ended early.")
      }
      writer.write(chunk)
      remaining -= chunk.length()
    }
  })
}

///|
fn AttachmentService::routes(
  self : AttachmentService,
  ctx : @moonback.ModuleContext,
) -> Unit raise {
  self.image_routes(ctx)
  ctx.post("/api/documents/:id/attachments", (req, res) => {
    guard attachment_user(self.db, req, res, mutation=true, write=true)
      is Some(user) else {
      return
    }
    try {
      guard metadata_body(req) is Some(body) else {
        raise @store.AttachmentInvalid
      }
      let request : AttachmentReservation = @json.from_json(body) catch {
        _ => raise @store.AttachmentInvalid
      }
      let (attachment, created) = self.db.reserve_attachment(
        user,
        req.params["id"].to_owned(),
        request.request_id,
        request.filename,
        request.size,
        request.sha256,
        request.content_type,
        self.limits(),
        @attachment_storage.now_seconds(),
        clipboard=request.clipboard.unwrap_or(false),
      )
      res.send_json(
        attachment.to_json(),
        status=if created { 201 } else { 200 },
        headers=private_headers(),
      )
    } catch {
      error => attachment_error(res, error)
    }
  })
  ctx.get("/api/documents/:id/attachments/:attachment", (req, res) => {
    guard attachment_user(self.db, req, res) is Some(user) else { return }
    let document_id = req.params["id"].to_owned()
    let id = req.params["attachment"].to_owned()
    try {
      let attachment = self.db.attachment(
        user,
        document_id,
        id,
        @attachment_storage.now_seconds(),
      )
      res.send_json(attachment.to_json(), headers=private_headers())
    } catch {
      @store.AttachmentMissing if @core.is_clipboard_attachment_id(
          document_id, id,
        ) &&
        self.db.document_access(user, document_id) is Some(_) =>
        // Open pages from a previous release poll this status after image
        // access reports that the representation is still being prepared.
        res.send_json(
          { "id": id, "status": "pending" },
          headers=private_headers(),
        )
      error => attachment_error(res, error)
    }
  })
  ctx.add_route(Put, "/api/documents/:id/attachments/:attachment/content", (
    req,
    res,
  ) => {
    guard attachment_user(self.db, req, res, mutation=true, write=true)
      is Some(user) else {
      return
    }
    self.upload(req, res, user) catch {
      error => attachment_error(res, error)
    }
  })
  ctx.add_route(Delete, "/api/documents/:id/attachments/:attachment", (req, res) => {
    guard attachment_user(self.db, req, res, mutation=true, write=true)
      is Some(user) else {
      return
    }
    try {
      let attachment = self.db.cancel_attachment(
        user,
        req.params["id"].to_owned(),
        req.params["attachment"].to_owned(),
        @attachment_storage.now_seconds(),
      )
      res.send_json(attachment.to_json(), headers=private_headers())
    } catch {
      error => attachment_error(res, error)
    }
  })
  ctx.get("/api/documents/:id/attachments/:attachment/office-preview", (
    req,
    res,
  ) => {
    guard attachment_user(self.db, req, res) is Some(user) else { return }
    self.preview_office(req, res, user) catch {
      OfficeConverterUnavailable =>
        res.send_json(
          { "message": "Legacy Office preview is unavailable." },
          status=501,
          headers=private_headers(),
        )
      OfficePreviewInvalid =>
        res.send_json(
          { "message": "This Office file could not be previewed." },
          status=422,
          headers=private_headers(),
        )
      error => attachment_error(res, error)
    }
  })
  ctx.get("/api/documents/:id/attachments/:attachment/content", (req, res) => {
    guard attachment_user(self.db, req, res) is Some(user) else { return }
    let object = self.db.attachment_content(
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
    // Once streaming starts, let MoonBack close a failed response instead of
    // attempting to append a JSON response to a partial binary download.
    self.content(res, object)
  })
  ctx.post("/api/documents/:id/attachment-access", (req, res) => {
    guard attachment_user(self.db, req, res, mutation=true) is Some(user) else {
      return
    }
    try {
      guard metadata_body(req) is Some(body) else {
        raise @store.AttachmentInvalid
      }
      let request : AttachmentAccessRequest = @json.from_json(body) catch {
        _ => raise @store.AttachmentInvalid
      }
      guard !request.attachment_ids.is_empty() &&
        request.attachment_ids.length() <= 64 &&
        request.attachment_ids.iter().all(id => id.length() <= 128) else {
        raise @store.AttachmentInvalid
      }
      let image = request.representation == Some("image")
      guard request.representation is None ||
        request.representation == Some("original") ||
        image else {
        raise @store.AttachmentInvalid
      }
      let document_id = req.params["id"].to_owned()
      guard self.db.document_access(user, document_id) is Some(permission) else {
        raise @store.AttachmentMissing
      }
      let entries : Map[String, Json] = Map([])
      for id in request.attachment_ids {
        if !entries.contains(id) {
          let entry : Json = try {
            let (dimensions, object) = if image {
              let (metadata, object) = self.db.image_content(
                user,
                document_id,
                id,
                @attachment_storage.now_seconds(),
              )
              (metadata.to_json(), object)
            } else {
              (
                Json::null(),
                self.db.attachment_content(
                  user,
                  document_id,
                  id,
                  @attachment_storage.now_seconds(),
                ),
              )
            }
            let proxy_url = "/api/documents/" +
              document_id +
              "/attachments/" +
              id +
              (if image { "/image" } else { "/content" })
            let now = @attachment_storage.now_seconds()
            let access : @attachment_storage.Access = if permission.shared_only {
              {
                url: proxy_url,
                expires_at: None,
                refresh_after: None,
                server_time: now,
              }
            } else {
              self.config
              .store(object.storage_id)
              .access(
                object.object_key,
                proxy_url,
                self.config.url_ttl_seconds,
                now,
                image~,
              )
            }
            {
              "attachment_id": Json(id),
              "access": access.to_json(),
              "image": dimensions,
            }
          } catch {
            error => {
              let (status, message) = if image &&
                error is @store.AttachmentMissing &&
                @core.is_clipboard_attachment_id(document_id, id) {
                (409, "The clipboard image is being prepared.")
              } else {
                attachment_failure(error)
              }
              {
                "attachment_id": Json(id),
                "error": { "status": Json(status), "message": Json(message) },
              }
            }
          }
          entries[id] = entry
        }
      }
      // Signing may yield; authorization is checked again before disclosing URLs.
      guard current_user(self.db, req).map(current => current.id) ==
        Some(user.id) &&
        self.db.document_metadata(user, document_id) is Some(_) else {
        raise @store.AttachmentMissing
      }
      res.send_json({ "attachments": Json(entries) }, headers=private_headers())
    } catch {
      error => attachment_error(res, error)
    }
  })
  ctx.get("/api/attachment-origin/:storage/*key", (req, res) => {
    let storage_id = req.params["storage"].to_owned()
    let key = req.params["key"].to_owned()
    guard self.config.stores.get(storage_id) is Some(store) &&
      store.allows_origin(
        req.headers.get("X-Ourdocs-CDN-Origin").unwrap_or("").to_owned(),
      ) else {
      attachment_error(res, @store.AttachmentMissing)
      return
    }
    let object = self.db.attachment_origin_object(storage_id, key) catch {
      error => {
        attachment_error(res, error)
        return
      }
    }
    self.content(
      res,
      object,
      origin=true,
      image=self.db.is_image_object(object.id),
    )
  })
}
