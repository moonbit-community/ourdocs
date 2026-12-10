///|
let document_import_schema : String =
  #|CREATE TABLE IF NOT EXISTS document_import_requests (
  #|  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  #|  request_id TEXT NOT NULL,
  #|  fingerprint TEXT NOT NULL,
  #|  document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  #|  PRIMARY KEY (user_id, request_id)
  #|);

///|
pub(all) suberror DocumentTransferError {
  TransferMissing
  TransferConflict
  TransferInvalid
  TransferTooLarge
}

///|
pub(all) struct ImportImage {
  attachment : AttachmentImage
  filename : String
  original : AttachmentObject
  presentation : AttachmentObject
}

///|
pub fn new_import_image_id() -> String {
  "att-" + random_hex(16)
}

///|
pub fn valid_import_title(title : String) -> Bool {
  valid_title(title.trim().to_owned())
}

///|
pub fn Store::check_import_target(
  self : Store,
  user : User,
  space : String,
  folder : String?,
) -> Unit raise {
  guard self.space(user, space) is Some(_) else { raise TransferMissing }
  if folder is Some(folder) && self.space_folder(space, folder) is None {
    raise TransferMissing
  }
}

///|
pub fn Store::find_import(
  self : Store,
  user : User,
  space : String,
  request : String,
  fingerprint : String,
) -> Document? raise {
  guard attachment_hex(request, 32) && attachment_hex(fingerprint, 64) else {
    raise TransferInvalid
  }
  guard self.space(user, space) is Some(_) else { raise TransferMissing }
  let rows = self.db.query(
    "SELECT document_id, fingerprint FROM document_import_requests WHERE user_id = ? AND request_id = ?",
    [Text(user.id), Text(request)],
  )
  guard rows is [row] else { return None }
  guard row.text(1) == fingerprint else { raise TransferConflict }
  guard self.document_metadata(user, row.text(0)) is Some(document) &&
    document.space_id == space else {
    raise TransferMissing
  }
  Some(document)
}

///|
/// Record each object key before I/O so the ordinary attachment sweeper can
/// remove abandoned objects even if the import process stops mid-request.
pub fn Store::track_import_object(
  self : Store,
  attachment : String,
  storage_id : String,
  now : Int64,
) -> AttachmentAttempt raise {
  let attempt : AttachmentAttempt = {
    id: random_hex(16),
    attachment_id: attachment,
    storage_id,
    object_key: "objects/" + random_hex(32),
  }
  self.db.execute(
    "INSERT INTO attachment_upload_attempts(id, attachment_id, storage_id, object_key, expires_at) VALUES (?, ?, ?, ?, ?)",
    [
      Text(attempt.id),
      Text(attachment),
      Text(storage_id),
      Text(attempt.object_key),
      Int64(now + 300L),
    ],
  )
  |> ignore
  attempt
}

///|
fn Store::commit_import_object(
  self : Store,
  attachment : String,
  object : AttachmentObject,
  now : Int64,
) -> Unit raise {
  let rows = self.db.query(
    "SELECT id FROM attachment_upload_attempts WHERE id = ? AND attachment_id = ? AND storage_id = ? AND object_key = ? AND expires_at > ?",
    [
      Text(object.id),
      Text(attachment),
      Text(object.storage_id),
      Text(object.object_key),
      Int64(now),
    ],
  )
  guard rows.length() == 1 else { raise AttachmentInactive }
  self.db.execute(
    "INSERT INTO attachment_objects(id, storage_id, object_key, size, sha256, content_type, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)",
    [
      Text(object.id),
      Text(object.storage_id),
      Text(object.object_key),
      Int(object.size),
      Text(object.sha256),
      Text(object.content_type),
      Int64(now),
    ],
  )
  |> ignore
  self.forget_attachment_attempt(object.id)
}

///|
fn Store::publish_import_image(
  self : Store,
  id : String,
  author : String,
  image : ImportImage,
  now : Int64,
) -> Unit raise {
  let attachment = image.attachment.attachment_id
  let original = image.original
  self.commit_import_object(attachment, original, now)
  self.commit_import_object(attachment, image.presentation, now)
  self.db.execute(
    "INSERT INTO document_attachments(id, document_id, creator_id, request_id, filename, size, sha256, content_type, status, created_at, expires_at, object_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'ready', ?, ?, ?)",
    [
      Text(attachment),
      Text(id),
      Text(author),
      Text(original.id),
      Text(image.filename),
      Int(original.size),
      Text(original.sha256),
      Text(original.content_type),
      Int64(now),
      Int64(now),
      Text(original.id),
    ],
  )
  |> ignore
  self.db.execute(
    "INSERT INTO attachment_images(attachment_id, object_id, width, height) VALUES (?, ?, ?, ?)",
    [
      Text(attachment),
      Text(image.presentation.id),
      Int(image.attachment.width),
      Int(image.attachment.height),
    ],
  )
  |> ignore
}

///|
pub fn Store::publish_import(
  self : Store,
  user : User,
  space : String,
  folder : String?,
  title : String,
  request : String,
  fingerprint : String,
  initial : @core.Document,
  images : Array[ImportImage],
  space_bytes : Int64,
  now : Int64,
) -> (Document, Bool) raise {
  let title = title.trim().to_owned()
  guard valid_title(title) else { raise TransferInvalid }
  let session = match @collab.Session::new(client_id=fresh_client(), initial~) {
    Ok(session) => session
    Err(_) => raise TransferInvalid
  }
  defer session.destroy()
  let state = session.export_update()
  guard state.length() <= 2097152 else { raise TransferTooLarge }
  let image_ids = Set::from_array(
    images.map(image => image.attachment.attachment_id),
  )
  let references = Set([])
  for leaf in session.view().snapshot.document.leaves() {
    if leaf.kind is Image(image) {
      references.insert(image.attachment_id)
    }
  }
  guard image_ids.length() == images.length() &&
    references.length() == image_ids.length() &&
    references.iter().all(id => image_ids.contains(id)) else {
    raise TransferInvalid
  }

  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  if self.find_import(user, space, request, fingerprint) is Some(document) {
    self.db.commit()
    committed = true
    return (document, false)
  }
  self.check_import_target(user, space, folder)
  if !images.is_empty() {
    let bytes = images
      .iter()
      .fold(init=0L, (total, image) => {
        total +
        image.original.size.to_int64() +
        image.presentation.size.to_int64()
      })
    guard bytes <= space_bytes - self.attachment_space_bytes(space, now) else {
      raise AttachmentLimit
    }
  }
  guard self.insert_new_document(user, space, title, folder) is Some(id) else {
    raise TransferMissing
  }
  let schema = session.required_schema()
  self.activate_document_schema(schema)
  self.db.execute(
    "INSERT INTO document_states(document_id, state, schema_version, revision) VALUES (?, ?, ?, 1)",
    [Text(id), Blob(state), Int(schema)],
  )
  |> ignore
  self.index_document_blocks(
    id,
    document_search_blocks(session.view().snapshot.document),
    1,
  )
  for image in images {
    self.publish_import_image(id, user.id, image, now)
  }
  self.db.execute(
    "INSERT INTO document_import_requests(user_id, request_id, fingerprint, document_id) VALUES (?, ?, ?, ?)",
    [Text(user.id), Text(request), Text(fingerprint), Text(id)],
  )
  |> ignore
  let document = self.document_metadata(user, id).unwrap()
  self.db.commit()
  committed = true
  (document, true)
}

///|
pub fn Store::export_snapshot(
  self : Store,
  user : User,
  id : String,
) -> (Document, DocumentState) raise {
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  guard self.document_metadata(user, id) is Some(document) &&
    self.read_or_initialize_document_state(user, id, in_transaction=true)
    is Some(state) else {
    raise TransferMissing
  }
  self.db.commit()
  committed = true
  (document, state)
}
