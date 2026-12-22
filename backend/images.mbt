///|
#derive(ToJson)
pub(all) struct AttachmentImage {
  attachment_id : String
  width : Int32
  height : Int32
}

///|
/// Include prepared dimensions with the document so legacy image blocks can
/// reserve space before their access request starts. Never expose object keys.
pub fn Store::document_image_dimensions(
  self : Store,
  user : User,
  document_id : String,
) -> Map[String, @core.ImageDimensions] raise {
  let dimensions : Map[String, @core.ImageDimensions] = Map([])
  guard self.document_metadata(user, document_id) is Some(_) else {
    return dimensions
  }
  for
    row in self.db.query(
      "SELECT i.attachment_id, i.width, i.height FROM attachment_images i JOIN document_attachments a ON a.id = i.attachment_id WHERE a.document_id = ? AND a.status = 'ready'",
      [Text(document_id)],
    ) {
    dimensions[row.text(0)] = { width: row.int(1), height: row.int(2), }
  }
  dimensions
}

///|
pub fn Store::attachment_image(
  self : Store,
  user : User,
  document_id : String,
  id : String,
  now : Int64,
) -> AttachmentImage? raise {
  let _ = self.attachment_content(user, document_id, id, now)
  let rows = self.db.query(
    "SELECT width, height FROM attachment_images WHERE attachment_id = ?",
    [Text(id)],
  )
  if rows.is_empty() {
    None
  } else {
    Some({ attachment_id: id, width: rows[0].int(0), height: rows[0].int(1), })
  }
}

///|
pub fn Store::image_content(
  self : Store,
  user : User,
  document_id : String,
  id : String,
  now : Int64,
) -> (AttachmentImage, AttachmentObject) raise {
  guard self.attachment_image(user, document_id, id, now) is Some(image) else {
    raise AttachmentInactive
  }
  let row = self.db.query(
      "SELECT o.* FROM attachment_objects o JOIN attachment_images i ON i.object_id = o.id WHERE i.attachment_id = ?",
      [Text(id)],
    )[0]
  (image, row_attachment_object(row))
}

///|
pub fn Store::is_image_object(self : Store, id : String) -> Bool raise {
  !self.db
  .query("SELECT 1 FROM attachment_images WHERE object_id = ?", [Text(id)])
  .is_empty()
}

///|
pub fn Store::begin_image_upload(
  self : Store,
  user : User,
  document_id : String,
  id : String,
  storage_id : String,
  now : Int64,
) -> AttachmentAttempt raise {
  let original = self.attachment_upload(user, document_id, id, now)
  guard original.status == "ready" else { raise AttachmentInactive }
  guard original.content_type.has_prefix("image/") else {
    raise AttachmentInvalid
  }
  guard self.attachment_image(user, document_id, id, now) is None else {
    raise AttachmentConflict
  }
  let identity = "image:" + id
  guard self.db
    .query(
      "SELECT id FROM attachment_upload_attempts WHERE attachment_id = ? AND expires_at > ?",
      [Text(identity), Int64(now)],
    )
    .is_empty() else {
    raise AttachmentBusy
  }
  let attempt : AttachmentAttempt = {
    id: random_hex(16),
    attachment_id: identity,
    storage_id,
    object_key: "objects/" + random_hex(32),
  }
  self.db.execute(
    "INSERT INTO attachment_upload_attempts(id,attachment_id,storage_id,object_key,expires_at) VALUES (?, ?, ?, ?, ?)",
    [
      Text(attempt.id),
      Text(identity),
      Text(storage_id),
      Text(attempt.object_key),
      Int64(now + 90L),
    ],
  )
  |> ignore
  attempt
}

///|
pub fn Store::complete_image_upload(
  self : Store,
  user : User,
  document_id : String,
  id : String,
  attempt : AttachmentAttempt,
  width : Int32,
  height : Int32,
  size : Int32,
  sha256 : String,
  space_bytes : Int64,
  now : Int64,
) -> AttachmentImage raise {
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  let _ = self.attachment_upload(user, document_id, id, now)
  guard attempt.attachment_id == "image:" + id &&
    width > 0 &&
    height > 0 &&
    width <= 16384 &&
    height <= 16384 &&
    width.to_int64() * height.to_int64() <= 16777216L &&
    size > 0 else {
    raise AttachmentInvalid
  }
  guard self.db
    .query(
      "SELECT id FROM attachment_upload_attempts WHERE id = ? AND attachment_id = ? AND storage_id = ? AND object_key = ? AND expires_at > ?",
      [
        Text(attempt.id),
        Text(attempt.attachment_id),
        Text(attempt.storage_id),
        Text(attempt.object_key),
        Int64(now),
      ],
    )
    .length() ==
    1 else {
    raise AttachmentInactive
  }
  guard self.attachment_image(user, document_id, id, now) is None else {
    raise AttachmentConflict
  }
  let document = self.document_metadata(user, document_id).unwrap()
  guard size.to_int64() <=
    space_bytes - self.attachment_space_bytes(document.space_id, now) else {
    raise AttachmentLimit
  }
  self.db.execute(
    "INSERT INTO attachment_objects VALUES (?, ?, ?, ?, ?, 'image/png', ?)",
    [
      Text(attempt.id),
      Text(attempt.storage_id),
      Text(attempt.object_key),
      Int(size),
      Text(sha256),
      Int64(now),
    ],
  )
  |> ignore
  self.db.execute("INSERT INTO attachment_images VALUES (?, ?, ?, ?)", [
    Text(id),
    Text(attempt.id),
    Int(width),
    Int(height),
  ])
  |> ignore
  self.db.execute("DELETE FROM attachment_upload_attempts WHERE id = ?", [
    Text(attempt.id),
  ])
  |> ignore
  self.db.commit()
  committed = true
  { attachment_id: id, width, height, }
}

///|
fn Store::attachment_space_bytes(
  self : Store,
  space_id : String,
  now : Int64,
) -> Int64 raise {
  let originals = self.db.query(
    "SELECT COALESCE(SUM(a.size), 0) FROM document_attachments a JOIN documents d ON d.id = a.document_id WHERE d.space_id = ? AND (a.status = 'ready' OR (a.status = 'pending' AND a.expires_at > ?))",
    [Text(space_id), Int64(now)],
  )[0].int64(0)
  let images = self.db.query(
    "SELECT COALESCE(SUM(o.size), 0) FROM attachment_images i JOIN attachment_objects o ON o.id = i.object_id JOIN document_attachments a ON a.id = i.attachment_id JOIN documents d ON d.id = a.document_id WHERE d.space_id = ?",
    [Text(space_id)],
  )[0].int64(0)
  originals + images
}

///|
pub extend AttachmentImage with ToJson::{to_json}
