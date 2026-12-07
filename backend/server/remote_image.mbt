///|
async fn AttachmentService::import_remote_image(
  self : AttachmentService,
  req : @moonback.Request,
  user : @store.User,
  url : String,
  request_id : String,
  clipboard~ : Bool = false,
) -> @store.AttachmentImage {
  guard request_id.length() == 32 &&
    request_id.iter().all(ch => ch.is_ascii_digit() || (ch >= 'a' && ch <= 'f')) else {
    raise @store.AttachmentInvalid
  }
  guard self.uploads.try_acquire() else { raise @store.AttachmentBusy }
  defer self.uploads.release()
  let document_id = req.params["id"].to_owned()
  let source = self.config.temp_root +
    "/" +
    @attachment_storage.new_staging_name()
  let output = self.config.temp_root +
    "/" +
    @attachment_storage.new_staging_name()
  defer {
    @fs.remove(source) catch {
      _ => ()
    }
    @fs.remove(output) catch {
      _ => ()
    }
  }
  @async.with_timeout(45000, () => {
    let remote = @attachment_storage.download_remote_image(
      url,
      source,
      self.config.max_bytes,
    )
    let image = @attachment_storage.decode_image(
      source,
      output,
      self.config.max_bytes,
    )
    guard current_user(self.db, req).map(current => current.id) == Some(user.id) else {
      raise @store.AttachmentMissing
    }
    let filename = match remote.content_type {
      "image/jpeg" => "clipboard-image.jpg"
      "image/webp" => "clipboard-image.webp"
      _ => "clipboard-image.png"
    }
    let (attachment, created) = self.db.reserve_attachment(
      user,
      document_id,
      request_id,
      filename,
      remote.size,
      remote.sha256,
      remote.content_type,
      self.limits(),
      @attachment_storage.now_seconds(),
      clipboard~,
    )
    let id = attachment.id
    let mut ready = attachment.status == "ready"
    defer (if created && !ready && !clipboard {
      (self.db.cancel_attachment(
        user,
        document_id,
        id,
        @attachment_storage.now_seconds(),
      )
      |> ignore) catch {
        _ => ()
      }
    })
    if !ready {
      let attempt = self.db.begin_attachment_upload(
        user,
        document_id,
        id,
        self.config.default_store,
        self.limits().upload_lease_seconds,
        @attachment_storage.now_seconds(),
      )
      defer (self.db.release_attachment_attempt(
        attempt.id,
        @attachment_storage.now_seconds(),
      ) catch {
        _ => ()
      })
      self.config
      .store(attempt.storage_id)
      .put(attempt.object_key, source, remote.size, remote.sha256)
      guard current_user(self.db, req).map(current => current.id) ==
        Some(user.id) else {
        raise @store.AttachmentMissing
      }
      self.db.complete_attachment_upload(
        user,
        document_id,
        attempt,
        @attachment_storage.now_seconds(),
      )
      |> ignore
      ready = true
    }
    if self.db.attachment_image(
        user,
        document_id,
        id,
        @attachment_storage.now_seconds(),
      )
      is Some(image) {
      return image
    }
    let attempt = self.db.begin_image_upload(
      user,
      document_id,
      id,
      self.config.default_store,
      @attachment_storage.now_seconds(),
    )
    defer (self.db.release_attachment_attempt(
      attempt.id,
      @attachment_storage.now_seconds(),
    ) catch {
      _ => ()
    })
    self.publish_prepared_image(
      req, user, document_id, id, attempt, output, image,
    )
  })
}
