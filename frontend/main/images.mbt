///|
#derive(@json.FromJson)
priv struct ImageFileInfo {
  name : String
  size : Int32
  prefix : Array[Int32]
  dimensions : @core.ImageDimensions
}

///|
/// A file's extension and browser MIME hint do not determine its image format.
/// The backend still verifies the complete upload and fully decodes the image.
fn image_content_type(prefix : Array[Int32]) -> String? {
  match prefix {
    [137, 80, 78, 71, 13, 10, 26, 10, ..] => Some("image/png")
    [255, 216, 255, ..] => Some("image/jpeg")
    [82, 73, 70, 70, _, _, _, _, 87, 69, 66, 80, ..] => Some("image/webp")
    _ => None
  }
}

///|
priv struct ImageJob {
  file : @browser.ImageFile
  info : ImageFileInfo
  placement : @browser.ImagePlacement
  previous_text : String
  mut busy : Bool
}

///|
priv struct ImageCache {
  mut next_request : Double
  mut retried : Bool
  mut retryable : Bool
  mut waiting_since : Double
  mut waiting_for_clipboard : Bool
}

///|
priv struct Images {
  session : @collab.Session
  document_id : String
  owner : String
  sources : Map[String, @browser.ImageDisplay]
  jobs : Map[String, ImageJob]
  clipboard_jobs : Map[String, ClipboardImageJob]
  clipboard_queue : Array[String]
  mut clipboard_active : (String, ImageTransfer)?
  mut clipboard_refs : Set[String]
  cache : Map[String, ImageCache]
  mut editor_id : String
  mut notice : String
  mut access_started : Double
  mut access_busy : Bool
  mut disposed : Bool
  viewer_id : String
  mut viewer : ImageViewer
  downloads : Set[String]
  previews : Map[String, String]
}

///|
priv enum ImageMsg {
  TickImages
  RefreshImages
  PickImage(@browser.ImagePlacement)
  PickedImage(@browser.ImagePlacement, @browser.ImageFile)
  PasteClipboardImages(
    @browser.ClipboardDestination,
    @core.Fragment,
    Array[(String, @browser.ClipboardImageSource)],
  )
  ClipboardImagePreview(String, @browser.ImageFile, @core.ImageDimensions)
  ClipboardImageFinished(String, Bool)
  HashedImage(@browser.ImagePlacement, @browser.ImageFile, String)
  UploadProgress(String, Int32)
  DecodedImage(String, @browser.ImageDisplay, Bool)
  ReservedImage(ImageJob, Response)
  UploadedImage(String, Response)
  PreparedImage(String, Response)
  AccessImages(Array[String], Response)
  MetadataImage(String, Response)
  ImageEvent(String, String, String)
  CloseImageViewer
  ViewerEvent(ViewerInput)
  DownloadedImage(String, Bool)
}

///|
#derive(@json.FromJson)
priv struct ImageAccess {
  url : String
  expires_at : Json?
  refresh_after : Json?
  server_time : Double
}

///|
#derive(@json.FromJson)
priv struct ImageDimensions {
  width : Int32
  height : Int32
}

///|
#derive(@json.FromJson)
priv struct ImageAccessError {
  status : Int32
}

///|
#derive(@json.FromJson)
priv struct ImageAccessEntry {
  access : ImageAccess?
  image : ImageDimensions?
  error : ImageAccessError?
}

///|
#derive(@json.FromJson)
priv struct ImageAccessBatch {
  attachments : Map[String, ImageAccessEntry]
}

///|
fn Images::path(self : Images, id : String, suffix : String) -> String {
  "/api/documents/" +
  encoded(self.document_id) +
  "/attachments/" +
  encoded(id) +
  suffix
}

///|
fn Images::clipboard_uploading(self : Images, id : String) -> Bool {
  self.clipboard_active is Some((active, transfer)) &&
  active == id &&
  !image_transfer_stopped(transfer)
}

///|
fn Images::entry(self : Images, id : String) -> ImageCache {
  self.cache.get_or_init(id, () => {
    if @core.is_clipboard_attachment_id(self.document_id, id) {
      self.clipboard_refs.insert(id)
    }
    {
      next_request: 0.0,
      retried: false,
      retryable: false,
      waiting_since: now_ms(),
      waiting_for_clipboard: false,
    }
  })
}

///|
fn Images::failed(
  self : Images,
  id : String,
  retryable~ : Bool = false,
) -> Unit {
  let previous = self.sources.get(id).unwrap_or(@browser.ImageDisplay::empty())
  self.sources[id] = { ..previous, status: "failed", }
  for leaf in self.session.view().snapshot.document.leaves() {
    if leaf.kind is Image(attrs) && attrs.attachment_id == id {
      let display = self.image_display(leaf.id, id)
      if display.status != "ready" {
        self.sources["block:" + leaf.id + ":" + id] = {
          ..display,
          status: "failed",
        }
      }
    }
  }
  let entry = self.entry(id)
  entry.next_request = 1.0 / 0.0
  entry.retryable = retryable
  entry.waiting_for_clipboard = false
}

///|
fn Images::send_upload(
  self : Images,
  id : String,
  emit : @rabbita.Emit[ImageMsg],
) -> @rabbita.Cmd {
  guard self.jobs.get(id) is Some(job) && !job.busy else {
    return @rabbita.none
  }
  job.busy = true
  for leaf in self.session.view().snapshot.document.leaves() {
    if leaf.kind is Image(attrs) &&
      attrs.attachment_id == id &&
      self.image_display(leaf.id, id).status != "ready" {
      self.sources.remove("block:" + leaf.id + ":" + id) |> ignore
    }
  }
  self.sources[id] = {
    ..self.sources.get(id).unwrap_or(@browser.ImageDisplay::empty()),
    status: "uploading",
    progress: 0,
  }
  @cmd.custom_cmd(scheduler => {
    scheduler.add(
      @rabbita.perform(response => emit(UploadedImage(id, response)), () => {
        @json.from_json(
          @json.parse(
            upload_image_file(
              self.path(id, "/content"),
              job.file,
              self.owner,
              progress => {
                if !self.disposed {
                  scheduler.add(emit(UploadProgress(id, progress)))
                }
              },
              image_transfer(),
            ).wait(),
          ),
        ) catch {
          _ => { status: 0, data: Json::null(), }
        }
      }),
    )
  })
}

///|
fn Images::image_prepared(
  self : Images,
  id : String,
  emit : @rabbita.Emit[ImageMsg],
) -> @rabbita.Cmd {
  for leaf in self.session.view().snapshot.document.leaves() {
    if leaf.kind is Image(attrs) &&
      attrs.attachment_id == id &&
      self.image_display(leaf.id, id).status != "ready" {
      self.sources.remove("block:" + leaf.id + ":" + id) |> ignore
    }
  }
  self.entry(id).next_request = 0
  self.sources[id] = {
    ..self.sources.get(id).unwrap_or(@browser.ImageDisplay::empty()),
    status: "loading",
  }
  self.tick(emit)
}

///|
fn Images::tick(self : Images, emit : @rabbita.Emit[ImageMsg]) -> @rabbita.Cmd {
  if self.disposed || self.access_busy {
    return @rabbita.none
  }
  let visible : Array[VisibleImage] = @json.from_json(
    @json.parse(visible_image_ids(self.editor_id)),
  ) catch {
    _ => []
  }
  let wanted : Array[String] = []
  if !self.viewer.block.is_empty() &&
    !visible.any(item => item.block == self.viewer.block) {
    visible.push({
      block: self.viewer.block,
      attachment: self.viewer.attachment,
    })
  }
  for item in visible {
    guard self.image_attachment(item.block) == Some(item.attachment) else {
      continue
    }
    let id = item.attachment
    let entry = self.entry(id)
    let display = self.image_display(item.block, id)
    if (
        display.status != "ready" ||
        (self.viewer.block == item.block && self.viewer.loaded.is_empty())
      ) &&
      (display.status != "failed" || entry.waiting_for_clipboard) &&
      entry.next_request <= now_ms() &&
      !wanted.contains(id) &&
      !self.clipboard_jobs.contains(id) &&
      self.jobs.get(id).map(job => job.busy) != Some(true) {
      wanted.push(id)
      if wanted.length() == 32 {
        break
      }
    }
  }
  if wanted.is_empty() {
    return @rabbita.none
  }
  self.access_busy = true
  self.access_started = now_ms()
  request(
    "/api/documents/" + encoded(self.document_id) + "/attachment-access",
    "POST",
    { "attachment_ids": Json(wanted), "representation": "image" },
    emit.map(response => AccessImages(wanted, response)),
    owner=self.owner,
  )
}

///|
fn Images::update(
  self : Images,
  msg : ImageMsg,
  emit : @rabbita.Emit[ImageMsg],
) -> @rabbita.Cmd {
  if self.disposed {
    return @rabbita.none
  }
  match msg {
    DownloadedImage(id, success) => {
      self.downloads.remove(id)
      if !success {
        self.notice = "image.downloadFailed"
      }
      @rabbita.none
    }
    RefreshImages | TickImages => {
      if !self.viewer.block.is_empty() &&
        self.image_attachment(self.viewer.block) != Some(self.viewer.attachment) {
        self.viewer = ImageViewer::empty()
      }
      if msg is RefreshImages {
        @rabbita.batch([self.sync_clipboard_images(emit), self.tick(emit)])
      } else {
        self.tick(emit)
      }
    }
    ViewerEvent(input) => self.viewer_input(input, emit)
    UploadProgress(id, progress) => {
      if self.jobs.get(id).map(job => job.busy) == Some(true) ||
        self.clipboard_uploading(id) {
        let display = self.sources
          .get(id)
          .unwrap_or(@browser.ImageDisplay::empty())
        self.sources[id] = {
          ..display,
          progress,
          status: if progress == -1 {
            "processing"
          } else {
            display.status
          },
        }
      }
      @rabbita.none
    }
    DecodedImage(id, display, success) => {
      if !self.previews.contains(id) {
        return @rabbita.none
      }
      if !success {
        self.failed(id, retryable=true)
        return @rabbita.none
      }
      let preview_url = self.previews[id]
      self.previews.remove(id)
      self.sources[id] = { ..display, status: "ready", }
      for leaf in self.session.view().snapshot.document.leaves() {
        if leaf.kind is Image(attrs) && attrs.attachment_id == id {
          self.sources.remove("block:" + leaf.id + ":" + id) |> ignore
        }
      }
      @cmd.custom_cmd(
        _ => release_image_url(preview_url),
        kind=@cmd.after_render,
      )
    }
    PickImage(placement) => {
      if self.session.view().read_only || self.session.view().composing {
        return @rabbita.none
      }
      @rabbita.perform(file => emit(PickedImage(placement, file)), () => {
        pick_image_file().wait() catch {
          _ => empty_image_file()
        }
      })
    }
    PasteClipboardImages(placement, fragment, sources) =>
      self.paste_clipboard_images(placement, fragment, sources, emit)
    ClipboardImagePreview(id, file, dimensions) => {
      if self.clipboard_uploading(id) {
        let preview = self.previews.get_or_init(id, () => local_image_url(file))
        self.sources[id] = {
          ..@browser.ImageDisplay::empty(),
          url: preview,
          width: dimensions.width,
          height: dimensions.height,
          progress: 0,
          status: "uploading",
        }
      }
      @rabbita.none
    }
    ClipboardImageFinished(id, success) => {
      guard self.clipboard_active is Some((active, transfer)) && active == id else {
        return @rabbita.none
      }
      self.clipboard_active = None
      if image_transfer_stopped(transfer) {
        self.start_clipboard_image(emit)
      } else if success {
        self.clipboard_jobs.remove(id) |> ignore
        @rabbita.batch([
          self.image_prepared(id, emit),
          self.start_clipboard_image(emit),
        ])
      } else {
        self.failed(id)
        self.start_clipboard_image(emit)
      }
    }
    PickedImage(placement, file) => {
      if self.session.view().read_only ||
        self.session.view().composing ||
        image_file_size(file) == 0 {
        return @rabbita.none
      }
      if image_file_size(file) > 10485760 {
        self.notice = "image.invalid"
        return @rabbita.none
      }
      self.notice = "image.preparing"
      @rabbita.perform(raw => emit(HashedImage(placement, file, raw)), () => {
        image_file_info(file, image_transfer()).wait() catch {
          _ => ""
        }
      })
    }
    HashedImage(placement, file, raw) => {
      let block = placement.reference()
      // Detect supported formats from the same bytes used for the digest.
      let json = @json.parse(raw) catch {
        _ => {
          self.notice = "image.failed"
          return @rabbita.none
        }
      }
      guard json
        is {
          "name": String(name),
          "size": Number(size, ..),
          "sha256": String(sha256),
          ..
        } else {
        self.notice = "image.invalid"
        return @rabbita.none
      }
      guard self.session.view().snapshot.document
        .leaves()
        .iter()
        .find_first(leaf => leaf.id == block)
        is Some(leaf) else {
        self.notice = ""
        return @rabbita.none
      }
      let info : ImageFileInfo = @json.from_json(json) catch {
        _ => {
          self.notice = "image.invalid"
          return @rabbita.none
        }
      }
      guard info.size == size.to_int() &&
        info.dimensions.valid() &&
        image_content_type(info.prefix) is Some(type_) else {
        self.notice = "image.invalid"
        return @rabbita.none
      }
      let job : ImageJob = {
        file,
        info,
        placement,
        previous_text: leaf.text,
        busy: false,
      }
      request(
        "/api/documents/" + encoded(self.document_id) + "/attachments",
        "POST",
        {
          "request_id": Json(document_request_id()),
          "filename": Json(name),
          "size": Json(info.size),
          "sha256": Json(sha256),
          "content_type": Json(type_),
        },
        emit.map(response => ReservedImage(job, response)),
        owner=self.owner,
      )
    }
    ReservedImage(job, response) => {
      guard response.status == 200 || response.status == 201 else {
        self.notice = "image.failed"
        return @rabbita.none
      }
      guard response.data is { "id": String(id), .. } else {
        self.notice = "image.failed"
        return @rabbita.none
      }
      let view = self.session.view()
      guard !view.read_only &&
        !view.composing &&
        view.snapshot.document
        .leaves()
        .iter()
        .find_first(leaf => leaf.id == job.placement.reference())
        is Some(leaf) else {
        self.notice = ""
        return request(
          self.path(id, ""),
          "DELETE",
          Json::null(),
          emit.map(_ => RefreshImages),
          owner=self.owner,
        )
      }
      self.jobs[id] = job
      let preview_url = local_image_url(job.file)
      self.previews[id] = preview_url
      self.sources[id] = {
        ..@browser.ImageDisplay::empty(),
        url: preview_url,
        status: "uploading",
        width: job.info.dimensions.width,
        height: job.info.dimensions.height,
      }
      let attrs = @core.ImageAttributes::new(
        id,
        job.info.name,
        dimensions=job.info.dimensions,
      )
      let commands : Array[@core.Command] = []
      match job.placement {
        AtCursor(_) => {
          commands.push(Select(leaf.start, leaf.start))
          if leaf.text == job.previous_text &&
            leaf.text.has_prefix("/") &&
            !leaf.text.contains(" ") {
            commands.push(
              Replace(leaf.start, leaf.start + leaf.text.length(), ""),
            )
          }
          commands.push(InsertImage(attrs))
        }
        AtSelection(_, anchor, focus) => {
          guard self.session.resolve_selection(anchor, focus) is Some(selection) else {
            self.jobs.remove(id) |> ignore
            self.previews.remove(id) |> ignore
            release_image_url(preview_url)
            return @rabbita.none
          }
          let doc = view.snapshot.document
          commands.push(
            Select(
              doc.offset_of(selection.anchor),
              doc.offset_of(selection.focus),
            ),
          )
          commands.push(
            PasteFragment({
              version: 1,
              blocks: [@core.Block::Text("clipboard-image", Image(attrs), [])],
              open_start: false,
              open_end: false,
            }),
          )
        }
        BeforeBlock(_) | AfterBlock(_) =>
          commands.push(
            InsertBlock({
              reference: leaf.id,
              kind: Image(attrs),
              after: job.placement is AfterBlock(_),
              quoted: false,
            }),
          )
      }
      self.session.dispatch_group(commands)
      self.notice = ""
      self.send_upload(id, emit)
    }
    UploadedImage(id, response) => {
      guard self.jobs.get(id) is Some(job) else { return @rabbita.none }
      if response.status != 200 {
        job.busy = false
        self.failed(id)
        return @rabbita.none
      }
      self.sources[id] = {
        ..self.sources.get(id).unwrap_or(@browser.ImageDisplay::empty()),
        status: "processing",
        progress: -1,
      }
      @rabbita.perform(response => emit(PreparedImage(id, response)), () => {
        @json.from_json(
          @json.parse(
            prepare_image_response(self.path(id, "/image"), self.owner).wait(),
          ),
        ) catch {
          _ => { status: 0, data: Json::null(), }
        }
      })
    }
    PreparedImage(id, response) => {
      if self.jobs.get(id) is Some(job) {
        job.busy = false
      }
      if response.status != 200 {
        self.failed(id)
        return @rabbita.none
      }
      self.jobs.remove(id) |> ignore
      self.image_prepared(id, emit)
    }
    AccessImages(ids, response) => {
      self.access_busy = false
      let batch : ImageAccessBatch? = if response.status == 200 {
        Some(@json.from_json(response.data)) catch {
          _ => None
        }
      } else {
        None
      }
      let commands = []
      for id in ids {
        // A response started before a local upload must not replace its state.
        if self.jobs.contains(id) || self.clipboard_jobs.contains(id) {
          continue
        }
        let entry = self.entry(id)
        let result = batch.bind(batch => batch.attachments.get(id))
        if result is Some({ access: Some(access), image: Some(dimensions), .. }) &&
          dimensions.width > 0 &&
          dimensions.height > 0 &&
          safe_image_url(access.url) {
          let elapsed = (now_ms() - self.access_started) / 1000
          let remaining = access.expires_at
            .bind(image_json_number)
            .map(expiration => expiration - access.server_time - elapsed)
            .unwrap_or(3600.0)
          if remaining <= 2 {
            self.failed(id)
            continue
          }
          let next : @browser.ImageDisplay = {
            url: access.url,
            status: "loading",
            width: dimensions.width,
            height: dimensions.height,
            downloading: false,
            progress: -1,
          }
          if self.previews.contains(id) {
            commands.push(
              @rabbita.perform(
                success => emit(DecodedImage(id, next, success)),
                () => {
                  decode_uploaded_image(next.url).wait() catch {
                    _ => false
                  }
                },
              ),
            )
          } else {
            self.sources[id] = next
            for leaf in self.session.view().snapshot.document.leaves() {
              if leaf.kind is Image(attrs) && attrs.attachment_id == id {
                let previous = self.sources.get("block:" + leaf.id + ":" + id)
                if previous
                  .map(display => {
                    display.status == "ready" ||
                    (display.status == "failed" && !entry.waiting_for_clipboard)
                  })
                  .unwrap_or(false) {
                  continue
                }
                self.sources["block:" + leaf.id + ":" + id] = next
                commands.push(
                  @cmd.custom_cmd(
                    _ => reload_failed_image(self.editor_id, leaf.id),
                    kind=@cmd.after_render,
                  ),
                )
              }
            }
          }
          entry.next_request = now_ms() +
            access.refresh_after
            .bind(image_json_number)
            .map(refresh => refresh - access.server_time - elapsed)
            .unwrap_or(3600.0) *
            1000
          entry.waiting_for_clipboard = false
        } else if result.bind(result => result.error).map(error => error.status)
          is (Some(404) | Some(409)) &&
          @core.is_clipboard_attachment_id(self.document_id, id) {
          // Peers receive the block before the reservation. Keep checking less
          // often if the initial wait ends before the attachment is ready.
          if now_ms() - entry.waiting_since < 60000 {
            entry.next_request = now_ms() + 1500
          } else {
            if !entry.waiting_for_clipboard {
              self.failed(id, retryable=true)
            }
            entry.waiting_for_clipboard = true
            entry.next_request = now_ms() + 15000
          }
        } else if result.bind(result => result.error).map(error => error.status) ==
          Some(409) &&
          now_ms() - entry.waiting_since < 60000 {
          entry.next_request = now_ms() + 1500
          commands.push(
            request(
              self.path(id, ""),
              "GET",
              Json::null(),
              emit.map(response => MetadataImage(id, response)),
              owner=self.owner,
            ),
          )
        } else {
          self.failed(
            id,
            retryable=response.status == 0 ||
              response.status >= 500 ||
              result
              .bind(result => result.error)
              .map(error => error.status >= 500 || error.status == 409)
              .unwrap_or(false),
          )
        }
      }
      @rabbita.batch(commands)
    }
    MetadataImage(id, response) => {
      if self.jobs.contains(id) {
        return @rabbita.none
      }
      if response.status == 200 &&
        response.data is { "status": String(status), .. } {
        if status == "pending" {
          self.entry(id).waiting_since = now_ms()
          return @rabbita.none
        }
        if status == "ready" {
          return @rabbita.none
        }
      }
      self.failed(id)
      @rabbita.none
    }
    CloseImageViewer => {
      self.close_viewer()
      @rabbita.none
    }
    ImageEvent(requested_id, block, kind) => {
      if kind == "view" {
        self.open_viewer(block)
        return self.tick(emit)
      }
      if kind == "wake" {
        for id, entry in self.cache {
          if entry.retryable {
            entry.next_request = 0
            for leaf in self.session.view().snapshot.document.leaves() {
              if leaf.kind is Image(attrs) && attrs.attachment_id == id {
                let display = self.image_display(leaf.id, id)
                if display.status == "failed" {
                  self.sources["block:" + leaf.id + ":" + id] = {
                    ..display,
                    status: "loading",
                  }
                }
              }
            }
          }
        }
        return self.tick(emit)
      }
      guard self.image_attachment(block) is Some(id) &&
        (requested_id.is_empty() || requested_id == id) else {
        return @rabbita.none
      }
      let instance = self.entry("block:" + block + ":" + id)
      let entry = self.entry(id)
      let display = self.image_display(block, id)
      if kind == "download" {
        if display.status != "ready" || self.downloads.contains(id) {
          return @rabbita.none
        }
        self.downloads.insert(id)
        self.notice = ""
        return @rabbita.perform(success => emit(DownloadedImage(id, success)), () => {
          download_image_file(self.path(id, ""), self.owner).wait() catch {
            _ => false
          }
        })
      }
      if kind == "load" {
        self.sources["block:" + block + ":" + id] = {
          ..display,
          status: "ready",
        }
        return @rabbita.none
      }
      if kind == "retry" {
        if self.clipboard_jobs.contains(id) {
          if !self.clipboard_uploading(id) && !self.clipboard_queue.contains(id) {
            self.queue_clipboard_image(id)
          }
          return self.start_clipboard_image(emit)
        }
        instance.retried = false
        entry.waiting_since = now_ms()
        entry.next_request = 0
        self.sources["block:" + block + ":" + id] = {
          ..display,
          status: "loading",
        }
        if self.jobs.contains(id) {
          return self.send_upload(id, emit)
        }
      } else if kind == "error" {
        if instance.retried {
          self.sources["block:" + block + ":" + id] = {
            ..display,
            status: "failed",
          }
          return @rabbita.none
        }
        instance.retried = true
        entry.next_request = 0
        self.sources["block:" + block + ":" + id] = {
          ..display,
          status: "loading",
        }
      } else {
        return @rabbita.none
      }
      self.tick(emit)
    }
  }
}

///|
suberror ImageBinding {
  ImageBinding(Images, @rabbita.Emit[ImageMsg])
}

///|
fn load_image_binding(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  guard payload is ImageBinding(images, emit) else { return None }
  let mut tagger = emit
  images.session.observe("images:" + images.document_id, () => {
    scheduler.add(tagger(RefreshImages))
  })
  let events = listen_images(() => images.editor_id, (id, block, kind) => {
    scheduler.add(tagger(ImageEvent(id, block, kind)))
  })
  let viewer = listen_image_viewer(images.viewer_id, raw => {
    let input : ViewerInput? = Some(@json.from_json(@json.parse(raw))) catch {
      _ => None
    }
    if input is Some(input) {
      scheduler.add(tagger(ViewerEvent(input)))
    }
  })
  Some({
    unload: _ => {
      images.disposed = true
      stop_image_events(events)
      stop_image_viewer(viewer)
      remove_unsaved("images:" + encoded(images.document_id))
      images.session.unobserve("images:" + images.document_id)
      images.jobs.clear()
      if images.clipboard_active is Some((_, transfer)) {
        stop_image_transfer(transfer)
      }
      images.clipboard_jobs.clear()
      images.clipboard_queue.clear()
      for _, url in images.previews {
        release_image_url(url)
      }
      images.previews.clear()
      images.sources.clear()
      images.cache.clear()
    },
    update_tagger: payload => {
      if payload is ImageBinding(_, updated) {
        tagger = updated
      }
    },
  })
}

///|
fn image_component(
  session : @collab.Session,
  document_id : String,
  owner : String,
  language : @rabbita.Val[String],
  dimensions : Map[String, @core.ImageDimensions],
) -> (
  Images,
  @rabbita.Val[Map[String, @browser.ImageDisplay]],
  @rabbita.Emit[ImageMsg],
  @rabbita.Val[@html.Html],
) {
  let sources : Map[String, @browser.ImageDisplay] = Map([])
  let images : Images = {
    session,
    document_id,
    owner,
    sources,
    jobs: Map([]),
    clipboard_jobs: Map([]),
    clipboard_queue: [],
    clipboard_active: None,
    clipboard_refs: Set([]),
    cache: Map([]),
    editor_id: "",
    notice: "",
    access_busy: false,
    access_started: 0.0,
    disposed: false,
    viewer_id: "image-viewer-" + document_request_id(),
    viewer: ImageViewer::empty(),
    downloads: Set([]),
    previews: Map([]),
  }
  for id, size in dimensions {
    if size.valid() {
      // Known prepared images can load through the authorized proxy immediately.
      // A failed GET still uses the regular access and retry path.
      sources[id] = {
        ..@browser.ImageDisplay::empty(),
        url: images.path(id, "/image"),
        width: size.width,
        height: size.height,
      }
      images.entry(id).next_request = 1.0 / 0.0
    }
  }
  let (state, emit) = @rabbita.create_state_with_init(
    init=_ => ((sources.copy(), "", images.viewer), @rabbita.none),
    update=(_, msg, emit) => {
      let was_open = !images.viewer.block.is_empty()
      let command = images.update(msg, emit)
      set_unsaved(
        "images:" + encoded(document_id),
        images.jobs.iter().any(entry => entry.1.busy) ||
        images.clipboard_active is Some(_) ||
        !images.clipboard_queue.is_empty(),
      )
      let open = !images.viewer.block.is_empty()
      (
        (
          images.sources.map((key, display) => {
            let id = if key.has_prefix("block:") {
              key.split(":").last().unwrap().to_owned()
            } else {
              key
            }
            { ..display, downloading: images.downloads.contains(id), }
          }),
          images.notice,
          images.viewer,
        ),
        @rabbita.batch([
          command,
          @cmd.custom_cmd(
            _ => {
              if open != was_open {
                @modal.set_open(images.viewer_id, open, before_open=() => {
                  focus_image_view_opener(images.editor_id, images.viewer.block)
                })
              }
              sync_image_viewer(images.viewer_id)
            },
            kind=@cmd.after_render,
          ),
        ]),
      )
    },
    subscriptions=(_, emit) => {
      @sub.batch([
        @sub.every(1000, emit(TickImages)),
        @sub.custom_sub(
          "images:" + document_id,
          Local,
          ImageBinding(images, emit),
          @sub.SubLoader(load_image_binding),
        ),
      ])
    },
  )
  let sources = state.map(state => state.0)
  let notice = state.view2(language, (state, language) => {
    div([
      if state.1.is_empty() {
        nothing
      } else {
        p(
          class="image-upload-notice",
          attrs=@html.Attrs::build().role("status"),
          @i18n.text(language, state.1),
        )
      },
      images.viewer_view(language, emit(CloseImageViewer)),
    ])
  })
  (images, sources, emit, notice)
}

///|
fn safe_image_url(url : String) -> Bool {
  (url.has_prefix("/api/documents/") && !url.contains("\\")) ||
  url.has_prefix("https://") ||
  url.has_prefix("http://127.0.0.1:")
}

///|
fn image_json_number(value : Json) -> Double? {
  match value {
    Number(value, ..) => Some(value)
    _ => None
  }
}

///|
#derive(@json.FromJson)
priv struct VisibleImage {
  block : String
  attachment : String
}

///|
fn Images::image_attachment(self : Images, block : String) -> String? {
  self.session.view().snapshot.document
  .leaves()
  .iter()
  .find_first(leaf => leaf.id == block)
  .bind(leaf => {
    match leaf.kind {
      Image(attrs) => Some(attrs.attachment_id)
      _ => None
    }
  })
}

///|
fn Images::image_display(
  self : Images,
  block : String,
  attachment : String,
) -> @browser.ImageDisplay {
  self.sources
  .get("block:" + block + ":" + attachment)
  .unwrap_or_else(() => {
    self.sources.get(attachment).unwrap_or(@browser.ImageDisplay::empty())
  })
}
