///|
priv enum AttachmentMsg {
  DropFiles(@core.BlockDestination, Array[@browser.ImageFile])
  DroppedFiles(
    @core.BlockDestination,
    Array[@core.Block],
    Array[(String, @browser.ClipboardImageSource)],
    Bool,
  )
  OpenAttachment(String, @core.AttachmentAttributes, String)
  OfficeStateChanged(String, Int32)
  PdfStateChanged(String, Int32, Int32, Int32, Int32)
  PdfControl(String)
  CloseAttachment
  DownloadAttachment(String)
  AttachmentDownloaded(Bool)
}

///|
#derive(@json.FromJson)
priv struct DroppedFileInfo {
  name : String
  size : Int32
  image : Bool
  sha256 : String
}

///|
#derive(Eq)
priv struct AttachmentViewer {
  block : String
  file : @core.AttachmentAttributes
  request_id : String
  status : Int32?
  pdf : PdfView?
}

///|
#derive(Eq)
priv struct PdfView {
  page : Int32
  pages : Int32
  zoom : Int32
}

///|
#derive(Eq)
priv struct AttachmentState {
  viewer : AttachmentViewer?
  uploading : Bool
  notice : String
}

///|
fn attachment_component(
  images : Images,
  image_emit : @rabbita.Emit[ImageMsg],
  language : @rabbita.Val[String],
) -> (
  @rabbita.Emit[AttachmentMsg],
  @rabbita.Val[@browser.AttachmentRenderer],
  @rabbita.Val[@html.Html],
) {
  let dialog = "attachment-viewer-" + document_request_id()
  let upload_key = "attachments:" + encoded(images.document_id)
  let transfer = image_transfer()
  let (state, emit) = @rabbita.create_state_with_init(
    init=_ => ({ viewer: None, uploading: false, notice: "", }, @rabbita.none),
    update=(state, msg, emit) => {
      match msg {
        DropFiles(destination, files) => {
          let view = images.session.view()
          guard !state.uploading && !view.read_only && !view.composing else {
            return (state, @rabbita.none)
          }
          guard files.length() <= 16 else {
            return ({ ..state, notice: "attachment.tooMany", }, @rabbita.none)
          }
          set_unsaved(upload_key, true)
          let upload = @rabbita.perform(
            result => {
              let (blocks, sources, failed) = result
              emit(DroppedFiles(destination, blocks, sources, failed))
            },
            () => {
              prepare_dropped_files(images, files, transfer) catch {
                _ => ([], [], true)
              }
            },
          )
          (
            { ..state, uploading: true, notice: "attachment.uploading", },
            upload,
          )
        }
        DroppedFiles(destination, blocks, sources, failed) => {
          remove_unsaved(upload_key)
          let view = images.session.view()
          let block = match destination {
            Before(id)
            | After(id)
            | ReplaceEmpty(id)
            | AfterHeadingSection(id) => id
          }
          let unavailable = view.read_only ||
            view.composing ||
            view.snapshot.document.block(block) is None
          let notice = if unavailable || failed {
            "attachment.uploadFailed"
          } else {
            ""
          }
          let insert = if unavailable || blocks.is_empty() {
            @rabbita.none
          } else {
            image_emit(
              PasteClipboardImages(
                BlockBoundary(destination),
                { version: 1, blocks, open_start: false, open_end: false, },
                sources,
              ),
            )
          }
          ({ ..state, uploading: false, notice, }, insert)
        }
        OpenAttachment(block, file, language) => {
          let request_id = document_request_id()
          let next : AttachmentViewer = {
            block,
            file,
            request_id,
            status: None,
            pdf: None,
          }
          let opener = attachment_opener(dialog, block)
          if @core.attachment_extension(file.filename) == "pdf" {
            if file.size > 32 * 1024 * 1024 {
              return (
                { ..state, viewer: Some({ ..next, status: Some(413), }), },
                @modal.show(dialog, opener~),
              )
            }
            let open_pdf = @cmd.custom_cmd(
              scheduler => {
                @modal.set_open(dialog, true, opener~)
                mount_pdf_viewer(
                  dialog,
                  images.path(file.attachment_id, "/content"),
                  images.owner,
                  (status, page, pages, zoom) => {
                    scheduler.add(
                      emit(
                        PdfStateChanged(request_id, status, page, pages, zoom),
                      ),
                    )
                  },
                )
              },
              kind=@cmd.after_render,
            )
            return ({ ..state, viewer: Some(next), }, open_pdf)
          }
          let open_office = @cmd.custom_cmd(
            scheduler => {
              @modal.set_open(dialog, true, opener~)
              mount_office_viewer(
                dialog,
                images.path(file.attachment_id, "/office-preview"),
                images.owner,
                file.filename,
                language,
                status => {
                  scheduler.add(emit(OfficeStateChanged(request_id, status)))
                },
                () => scheduler.add(emit(CloseAttachment)),
              )
            },
            kind=@cmd.after_render,
          )
          ({ ..state, viewer: Some(next), }, open_office)
        }
        OfficeStateChanged(id, status) => {
          guard state.viewer is Some(viewer) && viewer.request_id == id else {
            return (state, @rabbita.none)
          }
          (
            { ..state, viewer: Some({ ..viewer, status: Some(status), }), },
            @rabbita.none,
          )
        }
        PdfStateChanged(id, status, page, pages, zoom) => {
          guard state.viewer is Some(viewer) && viewer.request_id == id else {
            return (state, @rabbita.none)
          }
          let pdf = if status == 200 {
            Some({ page, pages, zoom, })
          } else {
            None
          }
          (
            { ..state, viewer: Some({ ..viewer, pdf, status: Some(status), }), },
            @rabbita.none,
          )
        }
        PdfControl(action) =>
          (state, @cmd.custom_cmd(_ => control_pdf_viewer(dialog, action)))
        CloseAttachment =>
          (
            { ..state, viewer: None, },
            @rabbita.batch([
              @cmd.custom_cmd(_ => {
                stop_pdf_viewer(dialog)
                stop_office_viewer(dialog)
              }),
              @modal.close(dialog),
            ]),
          )
        DownloadAttachment(id) =>
          (
            state,
            @rabbita.perform(success => emit(AttachmentDownloaded(success)), () => {
              download_image_file(images.path(id, ""), images.owner).wait() catch {
                _ => false
              }
            }),
          )
        AttachmentDownloaded(success) => {
          let notice = if success { "" } else { "attachment.downloadFailed" }
          ({ ..state, notice, }, @rabbita.none)
        }
      }
    },
    subscriptions=(_, _) => {
      @sub.custom_sub(
        upload_key,
        Local,
        AttachmentBinding(transfer, upload_key, dialog),
        @sub.SubLoader(load_attachment_binding),
      )
    },
  )
  let renderer = language.map(language => @browser.AttachmentRenderer::{
    identity: language,
    render: (block, file) => {
      attachment_card(dialog, block, file, language, emit)
    },
  })
  let chrome = state.view2(language, (state, language) => {
    div([
      if state.notice.is_empty() {
        nothing
      } else {
        p(
          class="image-upload-notice",
          attrs=Attrs::build().role("status"),
          @i18n.text(language, state.notice),
        )
      },
      attachment_viewer(dialog, state.viewer, language, emit),
    ])
  })
  (emit, renderer, chrome)
}

///|
priv suberror AttachmentBinding {
  AttachmentBinding(ImageTransfer, String, String)
}

///|
fn load_attachment_binding(
  payload : Error,
  _ : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  guard payload is AttachmentBinding(transfer, key, dialog) else { return None }
  Some({
    unload: _ => {
      stop_image_transfer(transfer)
      stop_pdf_viewer(dialog)
      stop_office_viewer(dialog)
      remove_unsaved(key)
    },
    update_tagger: _ => (),
  })
}

///|
async fn prepare_dropped_files(
  images : Images,
  files : Array[@browser.ImageFile],
  transfer : ImageTransfer,
) -> (Array[@core.Block], Array[(String, @browser.ClipboardImageSource)], Bool) {
  let blocks = []
  let sources = []
  let mut failed = false
  for index, file in files {
    if image_transfer_stopped(transfer) {
      break
    }
    let slot = "dropped-file-" + index.to_string()
    try {
      let info : DroppedFileInfo = @json.from_json(
        @json.parse(dropped_file_info(file).wait()),
      )
      if image_transfer_stopped(transfer) {
        break
      }
      if info.image {
        sources.push((slot, @browser.ClipboardFile(file)))
        blocks.push(
          @core.Block::Text(
            slot,
            Image(@core.ImageAttributes::new(slot, info.name)),
            [],
          ),
        )
      } else if images.upload_attachment(file, info, transfer) is Some(attrs) {
        blocks.push(@core.Block::Text(slot, Attachment(attrs), []))
      } else {
        failed = true
      }
    } catch {
      _ => failed = true
    }
  }
  (blocks, sources, failed)
}

///|
async fn Images::upload_attachment(
  self : Images,
  file : @browser.ImageFile,
  info : DroppedFileInfo,
  transfer : ImageTransfer,
) -> @core.AttachmentAttributes? {
  let body : Json = {
    "request_id": Json(document_request_id()),
    "filename": Json(info.name),
    "size": Json(info.size),
    "sha256": Json(info.sha256),
    "content_type": "application/octet-stream",
  }
  let reservation : Response = @json.from_json(
    @json.parse(
      fetch_response(
        "/api/documents/" + encoded(self.document_id) + "/attachments",
        "POST",
        body.stringify(),
        self.owner,
      ).wait(),
    ),
  )
  guard (reservation.status == 200 || reservation.status == 201) &&
    reservation.data is { "id": String(id), .. } else {
    return None
  }
  let uploaded : Response? = Some(
    @json.from_json(
      @json.parse(
        upload_image_file(
          self.path(id, "/content"),
          file,
          self.owner,
          _ => (),
          transfer,
        ).wait(),
      ),
    ),
  ) catch {
    _ => None
  }
  let ready = if uploaded is Some({ status: 200, .. }) {
    true
  } else if image_transfer_stopped(transfer) {
    false
  } else {
    // The upload may have committed before its response was lost.
    let response : Response = @json.from_json(
      @json.parse(
        fetch_response(self.path(id, ""), "GET", "", self.owner).wait(),
      ),
    )
    response.status == 200 &&
    response.data is { "id": String(confirmed), "status": String("ready"), .. } &&
    confirmed == id
  }
  if ready {
    Some({ attachment_id: id, filename: info.name, size: info.size, })
  } else {
    fetch_response(self.path(id, ""), "DELETE", "null", self.owner).wait()
    |> ignore
    None
  }
}

///|
extern "js" fn dropped_file_info(
  file : @browser.ImageFile,
) -> @js.Promise[String] =
  #|async file => {
  #| if (file.size <= 0 || file.size > 104857600) throw new Error('Invalid file size');
  #| const prefix = new Uint8Array(await file.slice(0, 12).arrayBuffer());
  #| const png = [137,80,78,71,13,10,26,10].every((byte, i) => prefix[i] === byte);
  #| const jpeg = prefix[0] === 255 && prefix[1] === 216 && prefix[2] === 255;
  #| const webp = String.fromCharCode(...prefix.slice(0,4)) === 'RIFF' && String.fromCharCode(...prefix.slice(8,12)) === 'WEBP';
  #| const image = png || jpeg || webp || file.type.startsWith('image/') || /\.(png|jpe?g|webp|gif|avif|svg|bmp|ico|tiff?|heic|heif)$/i.test(file.name);
  #| const digest = image ? [] : new Uint8Array(await crypto.subtle.digest('SHA-256', await file.arrayBuffer()));
  #| return JSON.stringify({ name: file.name, size: file.size, image, sha256: Array.from(digest, b => b.toString(16).padStart(2, '0')).join('') });
  #|}
