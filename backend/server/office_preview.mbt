///|
const OFFICE_PREVIEW_MAX_BYTES : Int32 = 10 * 1024 * 1024

///|
fn validate_office_view(filename : String, bytes : Bytes) -> Unit raise {
  let archive = @zip.read_all(
    bytes,
    limits=@zip.ReadLimits(
      max_package_bytes=OFFICE_PREVIEW_MAX_BYTES,
      max_entries=1024,
      max_entry_uncompressed_bytes=8 * 1024 * 1024,
      max_total_uncompressed_bytes=32 * 1024 * 1024,
    ),
  )
  @office.detect_archive_format(
    filename,
    archive,
    max_xml_part_bytes=4 * 1024 * 1024,
    max_xml_total_units=16 * 1024 * 1024,
  )
  |> ignore
  let budget = @docx_xml.xml_read_budget(
    max_source_units=16 * 1024 * 1024,
    max_tokens=400000,
    max_materialized_chars=8 * 1024 * 1024,
    max_token_chars=262144,
  )
  for part in archive.entries() {
    let name = part.name().to_lower()
    if name.has_suffix(".xml") || name.has_suffix(".rels") {
      @docx_xml.read_xml_bytes_limited(part.data(), budget) |> ignore
    }
  }
}

///|
async fn convert_legacy_office(
  root : String,
  extension : String,
  target : String,
  bytes : Bytes,
) -> Bytes {
  guard bytes.length() >= 8 &&
    bytes[:8] == b"\xd0\xcf\x11\xe0\xa1\xb1\x1a\xe1"[:] else {
    raise @attachment_storage.UploadInvalid
  }
  // The converter is an isolated host command. Pass only a private job
  // directory and fixed extensions, and give it no server environment.
  let converter = @env.get_env_var("OURDOCS_OFFICE_CONVERTER").unwrap_or(
    "/srv/ourdocs/current/office-convert",
  )
  guard converter.has_prefix("/") && @fs.exists(converter) else {
    raise OfficeConverterUnavailable
  }
  let directory = root + "/" + @attachment_storage.new_staging_name()
  @fs.mkdir(directory, permission=0o700)
  defer (@fs.rmdir(directory, recursive=true) catch { _ => () })
  @fs.write_file(directory + "/input." + extension, bytes, permission=0o600)
  let output = @process.redirect_to_file("/dev/null", create_mode=OpenExisting)
  let status = @process.run(
    converter,
    [directory, extension, target][:],
    inherit_env=false,
    stdout=output,
    stderr=output,
    cancel_handler=@process.hard_cancel(),
  )
  if status == 69 {
    raise OfficeConverterUnavailable
  }
  guard status == 0 else { raise OfficePreviewInvalid }
  let path = directory + "/input." + target
  guard @fs.exists(path) && @fs.kind(path, follow_symlink=false) is Regular else {
    raise OfficePreviewInvalid
  }
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  let size = file.size()
  guard size > 0L && size <= OFFICE_PREVIEW_MAX_BYTES.to_int64() else {
    raise @attachment_storage.UploadTooLarge
  }
  file.read_exactly(size.to_int())
}

///|
priv suberror OfficeConverterUnavailable

///|
async fn AttachmentService::preview_office(
  self : AttachmentService,
  req : @moonback.Request,
  res : @moonback.Responder,
  user : @store.User,
) -> Unit {
  let document = req.params["id"].to_owned()
  let id = req.params["attachment"].to_owned()
  let now = @attachment_storage.now_seconds()
  let attachment = self.db.attachment(user, document, id, now)
  guard attachment.content_type == "application/octet-stream" &&
    @core.office_attachment_kind(attachment.filename) is Some(_) else {
    raise @store.AttachmentInvalid
  }
  let object = self.db.attachment_content(user, document, id, now)
  guard object.size <= OFFICE_PREVIEW_MAX_BYTES else {
    raise @attachment_storage.UploadTooLarge
  }
  guard self.office_previews.try_acquire() else {
    res.send_json(
      { "message": "Office previews are busy." },
      status=429,
      headers=private_headers(),
    )
    return
  }
  defer self.office_previews.release()
  let bytes = @async.with_timeout(20000, () => {
    let contents = Ref(b"")
    self.config
    .store(object.storage_id)
    .read(object.object_key, object.size, reader => {
      contents.val = reader.read_exactly(object.size)
    })
    let extension = @core.attachment_extension(attachment.filename)
    let (modern, bytes) = match extension {
      "doc" | "xls" | "ppt" => {
        let modern = extension + "x"
        (
          modern,
          convert_legacy_office(
            self.config.temp_root,
            extension,
            modern,
            contents.val,
          ),
        )
      }
      _ => (extension, contents.val)
    }
    validate_office_view("attachment." + modern, bytes) catch {
      _ => raise OfficePreviewInvalid
    }
    bytes
  })
  guard current_user(self.db, req).map(account => account.id) == Some(user.id) &&
    self.db.document_access(user, document) is Some(_) else {
    raise @store.AttachmentMissing
  }
  let headers = private_headers()
  headers["Content-Type"] = "application/octet-stream"
  headers["Content-Disposition"] = "attachment"
  headers["Content-Length"] = bytes.length().to_string()
  headers["Content-Security-Policy"] = "default-src 'none'; sandbox"
  let response = res.respond(headers~)
  response.write(bytes[:])
  response.flush()
}

///|
priv suberror OfficePreviewInvalid
