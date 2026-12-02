///|
async fn Images::import_clipboard_image(
  self : Images,
  source : @browser.ClipboardImageSource,
) -> @core.ImageAttributes? {
  let base = "/api/documents/" + encoded(self.document_id) + "/attachments"
  let request_id = document_request_id()
  let response : Response = try {
    match source {
      RemoteImage(url) => {
        let body : Json = { "url": Json(url), "request_id": Json(request_id) }
        @json.from_json(
          @json.parse(
            remote_image_response(
              base + "/remote-image",
              body.stringify(),
              self.owner,
            ).wait(),
          ),
        )
      }
      ClipboardFile(file) => {
        let size = image_file_size(file)
        guard size > 0 && size <= 10485760 else { return None }
        let raw = @json.parse(image_file_info(file).wait())
        let info : ImageFileInfo = @json.from_json(raw)
        guard raw is { "sha256": String(sha256), .. } &&
          info.dimensions.valid() &&
          info.size == size.to_int() &&
          image_content_type(info.prefix) is Some(content_type) else {
          return None
        }
        let body : Json = {
          "request_id": Json(request_id),
          "filename": Json(info.name),
          "size": Json(info.size),
          "sha256": Json(sha256),
          "content_type": Json(content_type),
        }
        let reservation : Response = @json.from_json(
          @json.parse(
            fetch_response(base, "POST", body.stringify(), self.owner).wait(),
          ),
        )
        guard (reservation.status == 200 || reservation.status == 201) &&
          reservation.data is { "id": String(id), .. } else {
          return None
        }
        let upload : Response = @json.from_json(
          @json.parse(
            upload_image_file(self.path(id, "/content"), file, self.owner, _ => {
              ()
            }).wait(),
          ),
        )
        if upload.status != 200 {
          fetch_response(self.path(id, ""), "DELETE", "null", self.owner).wait()
          |> ignore
          return None
        }
        @json.from_json(
          @json.parse(
            prepare_image_response(self.path(id, "/image"), self.owner).wait(),
          ),
        )
      }
    }
  } catch {
    _ => return None
  }
  guard response.status == 200 &&
    response.data
    is {
      "attachment_id": String(id),
      "width": Number(width, ..),
      "height": Number(height, ..),
      ..
    } else {
    return None
  }
  let image = @core.ImageAttributes::new(id, "", dimensions={
    width: width.to_int(),
    height: height.to_int(),
  })
  if image.valid() {
    Some(image)
  } else {
    None
  }
}

///|
extern "js" fn remote_image_response(
  path : String,
  body : String,
  owner : String,
) -> @js.Promise[String] =
  #|(path,body,owner)=>fetch(path,{
  #|  method:'POST',credentials:'same-origin',body,
  #|  headers:{'Content-Type':'application/json','X-Ourdocs-Request':'1','X-Ourdocs-User':owner},
  #|  signal:AbortSignal.timeout(47000)
  #|}).then(async response=>JSON.stringify({status:response.status,data:await response.json()}))
