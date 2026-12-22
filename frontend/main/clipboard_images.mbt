///|
priv struct ClipboardImageJob {
  source : @browser.ClipboardImageSource
  nonce : String
  mut paused : Bool
}

///|
fn Images::paste_clipboard_images(
  self : Images,
  placement : @browser.ClipboardDestination,
  fragment : @core.Fragment,
  sources : Array[(String, @browser.ClipboardImageSource)],
  emit : @rabbita.Emit[ImageMsg],
) -> @rabbita.Cmd {
  let view = self.session.view()
  guard !view.read_only && !view.composing else { return @rabbita.none }
  if sources.length() > 16 {
    self.notice = "image.invalid"
    return @rabbita.none
  }
  let placeholders : Map[String, @core.ImageAttributes] = Map([])
  let jobs = []
  for (slot, source) in sources {
    let nonce = document_request_id()
    let id = @core.clipboard_attachment_id(self.document_id, self.owner, nonce)
    placeholders[slot] = @core.ImageAttributes::new(id, "")
    jobs.push((id, { source, nonce, paused: false, }))
  }
  let content = @browser.resolve_clipboard_images(fragment, placeholders)
  match placement {
    TextSelection(anchor, focus) => {
      guard self.session.resolve_selection(anchor, focus) is Some(selection) else {
        return @rabbita.none
      }
      let document = view.snapshot.document
      self.session.dispatch_group([
        Select(
          document.offset_of(selection.anchor),
          document.offset_of(selection.focus),
        ),
        PasteFragment(content),
      ])
    }
    BlockBoundary(destination) => {
      let document = view.snapshot.document
      let (block, after) = match destination {
        Before(id) | ReplaceEmpty(id) => (id, false)
        After(id) => (id, true)
        AfterHeadingSection(id) => {
          guard document.heading_section(id).last() is Some(last) else {
            return @rabbita.none
          }
          (last.id(), true)
        }
      }
      guard document.block(block) is Some(reference) else {
        return @rabbita.none
      }
      let commands : Array[@core.Command] = []
      if destination is ReplaceEmpty(_) && reference.is_empty_paragraph() {
        let point = document.offset_of({ block, offset: 0, })
        commands.push(Select(point, point))
      } else {
        commands.push(
          InsertBlock({
            reference: block,
            kind: Paragraph,
            after,
            quoted: false,
          }),
        )
      }
      commands.push(PasteFragment(content))
      self.session.dispatch_group(commands)
    }
    TableCells(table, rows, columns) =>
      self.session.dispatch(PasteTableCells(table, rows, columns, content))
  }
  let inserted = Set([])
  let document = self.session.view().snapshot.document
  for leaf in document.leaves() {
    if leaf.kind is Image(attrs) {
      inserted.insert(attrs.attachment_id)
    }
  }
  for (id, job) in jobs {
    if inserted.contains(id) {
      self.clipboard_jobs[id] = job
      self.queue_clipboard_image(id)
    }
  }
  self.notice = ""
  let upload = self.start_clipboard_image(emit)
  if placement is TextSelection(_, _) && document != view.snapshot.document {
    let editor_id = self.editor_id
    @rabbita.batch([
      upload,
      @cmd.custom_cmd(
        _ => @browser.reveal_caret(editor_id),
        kind=@cmd.after_render,
      ),
    ])
  } else {
    upload
  }
}

///|
fn Images::queue_clipboard_image(self : Images, id : String) -> Unit {
  self.clipboard_queue.push(id)
  self.clipboard_refs.insert(id)
  for leaf in self.session.view().snapshot.document.leaves() {
    if leaf.kind is Image(attrs) && attrs.attachment_id == id {
      self.sources.remove("block:" + leaf.id + ":" + id) |> ignore
    }
  }
  self.sources[id] = {
    ..self.sources.get(id).unwrap_or(@browser.ImageDisplay::empty()),
    status: "processing",
    progress: -1,
  }
}

///|
fn Images::sync_clipboard_images(
  self : Images,
  emit : @rabbita.Emit[ImageMsg],
) -> @rabbita.Cmd {
  guard !self.clipboard_refs.is_empty() || !self.clipboard_jobs.is_empty() else {
    return @rabbita.none
  }
  let present : Set[String] = Set([])
  for leaf in self.session.view().snapshot.document.leaves() {
    if leaf.kind is Image(image) &&
      (
        self.clipboard_refs.contains(image.attachment_id) ||
        self.clipboard_jobs.contains(image.attachment_id)
      ) {
      present.insert(image.attachment_id)
    }
  }
  let removed : Set[String] = Set([])
  for id in self.clipboard_refs {
    if !present.contains(id) {
      removed.insert(id)
      if self.clipboard_jobs.get(id) is Some(job) {
        job.paused = true
      }
      if self.previews.get(id) is Some(url) {
        self.previews.remove(id)
        release_image_url(url)
      }
    }
  }
  self.clipboard_refs = present
  if !removed.is_empty() {
    fn obsolete(key : String) -> Bool {
      removed.contains(key.split(":").last().unwrap().to_owned())
    }
    for key in self.sources.keys().filter(obsolete).to_array() {
      self.sources.remove(key) |> ignore
    }
    for key in self.cache.keys().filter(obsolete).to_array() {
      self.cache.remove(key) |> ignore
    }
  }
  if self.clipboard_active is Some((id, transfer)) &&
    !present.contains(id) &&
    !image_transfer_stopped(transfer) {
    self.clipboard_jobs[id].paused = true
    stop_image_transfer(transfer)
  }
  for id in self.clipboard_queue {
    if !present.contains(id) {
      self.clipboard_jobs[id].paused = true
    }
  }
  self.clipboard_queue.retain(id => present.contains(id))
  // Undo can restore the same block and reservation while this document is open.
  for id in present {
    if self.clipboard_jobs.get(id) is Some({ paused: true, .. } as job) {
      job.paused = false
      self.queue_clipboard_image(id)
    }
  }
  self.start_clipboard_image(emit)
}

///|
fn Images::start_clipboard_image(
  self : Images,
  emit : @rabbita.Emit[ImageMsg],
) -> @rabbita.Cmd {
  guard self.clipboard_active is None && !self.clipboard_queue.is_empty() else {
    return @rabbita.none
  }
  let id = self.clipboard_queue.remove(0)
  let job = self.clipboard_jobs[id]
  let transfer = image_transfer()
  self.clipboard_active = Some((id, transfer))
  @cmd.custom_cmd(scheduler => {
    scheduler.add(
      @rabbita.perform(result => emit(ClipboardImageFinished(id, result)), () => {
        let success = self.import_clipboard_image(id, job, transfer, msg => {
          if !self.disposed && !image_transfer_stopped(transfer) {
            scheduler.add(emit(msg))
          }
        }) catch {
          _ => false
        }
        if image_transfer_stopped(transfer) {
          // Release the reservation before a queued undo can retry this ID.
          (fetch_response(self.path(id, ""), "DELETE", "null", self.owner).wait()
          |> ignore) catch {
            _ => ()
          }
        }
        success
      }),
    )
  })
}

///|
async fn Images::import_clipboard_image(
  self : Images,
  id : String,
  job : ClipboardImageJob,
  transfer : ImageTransfer,
  report : (ImageMsg) -> Unit,
) -> Bool {
  let base = "/api/documents/" + encoded(self.document_id) + "/attachments"
  let response : Response = match job.source {
    RemoteImage(url) => {
      let body : Json = {
        "url": Json(url),
        "request_id": Json(job.nonce),
        "clipboard": Json(true),
      }
      @json.from_json(
        @json.parse(
          clipboard_image_response(
            base + "/remote-image",
            body.stringify(),
            self.owner,
            47000,
            transfer,
          ).wait(),
        ),
      )
    }
    ClipboardFile(file) => {
      let size = image_file_size(file)
      guard size > 0 && size <= 10485760 else { return false }
      let raw = @json.parse(image_file_info(file, transfer).wait())
      let info : ImageFileInfo = @json.from_json(raw)
      guard !self.disposed &&
        !image_transfer_stopped(transfer) &&
        raw is { "sha256": String(sha256), .. } &&
        info.dimensions.valid() &&
        info.size == size.to_int() &&
        image_content_type(info.prefix) is Some(content_type) else {
        return false
      }
      report(ClipboardImagePreview(id, file, info.dimensions))
      let body : Json = {
        "request_id": Json(job.nonce),
        "filename": Json(info.name),
        "size": Json(info.size),
        "sha256": Json(sha256),
        "content_type": Json(content_type),
        "clipboard": Json(true),
      }
      let reservation : Response = @json.from_json(
        @json.parse(
          // Wait for the bounded reservation request so a deletion can
          // cancel the reservation even when it occurs during this call.
          fetch_response(base, "POST", body.stringify(), self.owner).wait(),
        ),
      )
      guard !self.disposed &&
        !image_transfer_stopped(transfer) &&
        (reservation.status == 200 || reservation.status == 201) &&
        reservation.data
        is { "id": String(reserved), "status": String(status), .. } &&
        reserved == id else {
        return false
      }
      if status != "ready" {
        let upload : Response = @json.from_json(
          @json.parse(
            upload_image_file(
              self.path(id, "/content"),
              file,
              self.owner,
              progress => report(UploadProgress(id, progress)),
              transfer,
            ).wait(),
          ),
        )
        guard upload.status == 200 && !self.disposed else { return false }
      }
      report(UploadProgress(id, -1))
      @json.from_json(
        @json.parse(
          clipboard_image_response(
            self.path(id, "/image"),
            "",
            self.owner,
            35000,
            transfer,
          ).wait(),
        ),
      )
    }
  }
  response.status == 200 &&
  response.data is { "attachment_id": String(attachment), .. } &&
  attachment == id
}

///|
extern "js" fn clipboard_image_response(
  path : String,
  body : String,
  owner : String,
  timeout : Int32,
  transfer : ImageTransfer,
) -> @js.Promise[String] =
  #|async (path,body,owner,timeout,transfer) => {
  #|  const {signal} = transfer;
  #|  if (signal.aborted) throw signal.reason;
  #|  const request = new AbortController();
  #|  const stop = () => request.abort();
  #|  signal.addEventListener('abort',stop,{once:true});
  #|  const timer = setTimeout(stop,timeout);
  #|  try {
  #|    const response = await fetch(path,{
  #|      method:'POST',credentials:'same-origin',body:body||undefined,
  #|      headers:{...(body?{'Content-Type':'application/json'}:{}),'X-Ourdocs-Request':'1','X-Ourdocs-User':owner},
  #|      signal:request.signal
  #|    });
  #|    return JSON.stringify({status:response.status,data:await response.json()});
  #|  } finally {
  #|    clearTimeout(timer);
  #|    signal.removeEventListener('abort',stop);
  #|  }
  #|}
