///|
pub(all) suberror AttachmentError {
  AttachmentMissing
  AttachmentInvalid
  AttachmentConflict
  AttachmentLimit
  AttachmentInactive
  AttachmentBusy
}

///|
pub(all) struct AttachmentLimits {
  max_bytes : Int32
  pending_per_user : Int32
  space_bytes : Int64
  reservation_seconds : Int32
  upload_lease_seconds : Int32
}

///|
pub(all) struct Attachment {
  id : String
  document_id : String
  filename : String
  size : Int32
  sha256 : String
  content_type : String
  status : String
  created_at : Int64
  expires_at : Int64
}

///|
pub(all) struct AttachmentObject {
  id : String
  storage_id : String
  object_key : String
  size : Int32
  sha256 : String
  content_type : String
}

///|
pub(all) struct AttachmentAttempt {
  id : String
  attachment_id : String
  storage_id : String
  object_key : String
}

///|
fn attachment_hex(value : String, length : Int32) -> Bool {
  value.length() == length &&
  value.iter().all(ch => ch.is_ascii_digit() || (ch >= 'a' && ch <= 'f'))
}

///|
fn row_attachment(row : @moondb.Row, now : Int64) -> Attachment raise {
  let status = row.text_by("status")
  let expires_at = row.int64_by("expires_at")
  {
    id: row.text_by("id"),
    document_id: row.text_by("document_id"),
    filename: row.text_by("filename"),
    size: row.int_by("size"),
    sha256: row.text_by("sha256"),
    content_type: row.text_by("content_type"),
    status: if status == "pending" && expires_at <= now {
      "expired"
    } else {
      status
    },
    created_at: row.int64_by("created_at"),
    expires_at,
  }
}

///|
/// Store names are persistent identities, not aliases for mutable locations.
pub fn Store::register_attachment_store(
  self : Store,
  id : String,
  identity : String,
) -> Unit raise {
  let previous = self.db.query(
    "SELECT identity FROM attachment_stores WHERE id = ?",
    [Text(id)],
  )
  if !previous.is_empty() && previous[0].text(0) != identity {
    fail("An attachment store changed location. Use a new store identifier.")
  }
  self.db.execute(
    "INSERT INTO attachment_stores(id, identity) VALUES (?, ?) ON CONFLICT(id) DO NOTHING",
    [Text(id), Text(identity)],
  )
  |> ignore
}

///|
pub fn Store::attachment_store_ids(self : Store) -> Array[String] raise {
  self.db.query("SELECT id FROM attachment_stores", []).map(row => row.text(0))
}

///|
/// A rejected configuration must not register partial state that prevents
/// restoring the last working configuration.
pub fn Store::configure_attachment_stores(
  self : Store,
  identities : Map[String, String],
) -> Unit raise {
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  for row in self.db.query("SELECT id, identity FROM attachment_stores", []) {
    guard identities.get(row.text(0)) == Some(row.text(1)) else {
      fail(
        "Retain every registered attachment store and its original location.",
      )
    }
  }
  for id, identity in identities {
    self.register_attachment_store(id, identity)
  }
  self.db.commit()
  committed = true
}

///|
pub fn Store::attachment(
  self : Store,
  user : User,
  document_id : String,
  id : String,
  now : Int64,
) -> Attachment raise {
  guard self.document_access(user, document_id) is Some(_) else {
    raise AttachmentMissing
  }
  let rows = self.db.query(
    "SELECT * FROM document_attachments WHERE id = ? AND document_id = ?",
    [Text(id), Text(document_id)],
  )
  guard rows.length() == 1 else { raise AttachmentMissing }
  row_attachment(rows[0], now)
}

///|
/// Reservations include their declared bytes in the space quota immediately.
/// All metadata operations are synchronous short moondb transactions.
pub fn Store::reserve_attachment(
  self : Store,
  user : User,
  document_id : String,
  request_id : String,
  filename : String,
  size : Int32,
  sha256 : String,
  content_type : String,
  limits : AttachmentLimits,
  now : Int64,
  clipboard~ : Bool = false,
) -> (Attachment, Bool) raise {
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  guard self.document_access(user, document_id) is Some({ can_edit: true, .. }) &&
    self.document_metadata(user, document_id) is Some(document) else {
    raise AttachmentMissing
  }
  guard attachment_hex(request_id, 32) &&
    attachment_hex(sha256, 64) &&
    !filename.is_empty() &&
    filename.length() <= 255 &&
    filename
    .iter()
    .all(ch => {
      ch.to_int() >= 32 && ch.to_int() != 127 && ch != '/' && ch != '\\'
    }) &&
    size > 0 &&
    (
      content_type == "image/png" ||
      content_type == "image/jpeg" ||
      content_type == "image/webp" ||
      (content_type == "application/octet-stream" && !clipboard)
    ) else {
    raise AttachmentInvalid
  }
  let previous = self.db.query(
    "SELECT * FROM document_attachments WHERE document_id = ? AND creator_id = ? AND request_id = ?",
    [Text(document_id), Text(user.id), Text(request_id)],
  )
  let clipboard_id = if clipboard {
    Some(@core.clipboard_attachment_id(document_id, user.id, request_id))
  } else {
    None
  }
  let mut restart = false
  if !previous.is_empty() {
    let existing = row_attachment(previous[0], now)
    guard existing.filename == filename &&
      existing.size == size &&
      existing.sha256 == sha256 &&
      existing.content_type == content_type &&
      clipboard_id.map(id => id == existing.id).unwrap_or(true) else {
      raise AttachmentConflict
    }
    if clipboard &&
      (existing.status == "cancelled" || existing.status == "expired") {
      restart = true
    } else {
      self.db.commit()
      committed = true
      return (existing, false)
    }
  }
  guard size <= limits.max_bytes else { raise AttachmentLimit }
  self.db.execute(
    "UPDATE document_attachments SET status = 'expired', upload_id = NULL WHERE status = 'pending' AND expires_at <= ?",
    [Int64(now)],
  )
  |> ignore
  let pending = self.db.query(
    "SELECT COUNT(*) FROM document_attachments WHERE creator_id = ? AND status = 'pending'",
    [Text(user.id)],
  )[0].int(0)
  let used = self.attachment_space_bytes(document.space_id, now)
  guard pending < limits.pending_per_user &&
    size.to_int64() <= limits.space_bytes - used else {
    raise AttachmentLimit
  }
  let id = clipboard_id.unwrap_or_else(() => "att-" + random_hex(16))
  let expires_at = now + limits.reservation_seconds.to_int64()
  if restart {
    self.db.execute(
      "UPDATE document_attachments SET status = 'pending', expires_at = ?, upload_id = NULL WHERE id = ?",
      [Int64(expires_at), Text(id)],
    )
    |> ignore
  } else {
    self.db.execute(
      "INSERT INTO document_attachments(id, document_id, creator_id, request_id, filename, size, sha256, content_type, status, created_at, expires_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'pending', ?, ?)",
      [
        Text(id),
        Text(document_id),
        Text(user.id),
        Text(request_id),
        Text(filename),
        Int(size),
        Text(sha256),
        Text(content_type),
        Int64(now),
        Int64(expires_at),
      ],
    )
    |> ignore
  }
  let attachment = self.attachment(user, document_id, id, now)
  self.db.commit()
  committed = true
  (attachment, !restart)
}

///|
/// Only the creator can upload or cancel, including idempotent ready retries.
pub fn Store::attachment_upload(
  self : Store,
  user : User,
  document_id : String,
  id : String,
  now : Int64,
) -> Attachment raise {
  guard self.document_access(user, document_id) is Some({ can_edit: true, .. }) else {
    raise AttachmentMissing
  }
  let attachment = self.attachment(user, document_id, id, now)
  let creator = self.db.query(
    "SELECT creator_id FROM document_attachments WHERE id = ?",
    [Text(id)],
  )[0].text(0)
  guard creator == user.id else { raise AttachmentMissing }
  guard attachment.status == "pending" || attachment.status == "ready" else {
    raise AttachmentInactive
  }
  attachment
}

///|
pub fn Store::begin_attachment_upload(
  self : Store,
  user : User,
  document_id : String,
  id : String,
  storage_id : String,
  lease_seconds : Int32,
  now : Int64,
) -> AttachmentAttempt raise {
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  let attachment = self.attachment_upload(user, document_id, id, now)
  guard attachment.status == "pending" else { raise AttachmentConflict }
  let active = self.db.query(
    "SELECT t.id FROM attachment_upload_attempts t JOIN document_attachments a ON a.upload_id = t.id WHERE a.id = ? AND t.expires_at > ?",
    [Text(id), Int64(now)],
  )
  guard active.is_empty() else { raise AttachmentBusy }
  let attempt : AttachmentAttempt = {
    id: random_hex(16),
    attachment_id: id,
    storage_id,
    object_key: "objects/" + random_hex(32),
  }
  self.db.execute(
    "INSERT INTO attachment_upload_attempts(id, attachment_id, storage_id, object_key, expires_at) VALUES (?, ?, ?, ?, ?)",
    [
      Text(attempt.id),
      Text(id),
      Text(storage_id),
      Text(attempt.object_key),
      Int64(now + lease_seconds.to_int64()),
    ],
  )
  |> ignore
  self.db.execute(
    "UPDATE document_attachments SET upload_id = ? WHERE id = ?",
    [Text(attempt.id), Text(id)],
  )
  |> ignore
  self.db.commit()
  committed = true
  attempt
}

///|
/// Called only after durable object publication. The lease and permission are
/// checked again after I/O; a stale upload can never resurrect a reservation.
pub fn Store::complete_attachment_upload(
  self : Store,
  user : User,
  document_id : String,
  attempt : AttachmentAttempt,
  now : Int64,
) -> Attachment raise {
  self.db.begin()
  let mut committed = false
  defer (if !committed { self.db.rollback() catch { _ => () } })
  let attachment = self.attachment_upload(
    user,
    document_id,
    attempt.attachment_id,
    now,
  )
  guard attachment.status == "pending" else { raise AttachmentConflict }
  let rows = self.db.query(
    "SELECT t.id FROM attachment_upload_attempts t JOIN document_attachments a ON a.upload_id = t.id WHERE a.id = ? AND t.id = ? AND t.storage_id = ? AND t.object_key = ? AND t.expires_at > ?",
    [
      Text(attachment.id),
      Text(attempt.id),
      Text(attempt.storage_id),
      Text(attempt.object_key),
      Int64(now),
    ],
  )
  guard rows.length() == 1 else { raise AttachmentInactive }
  self.db.execute(
    "INSERT INTO attachment_objects(id, storage_id, object_key, size, sha256, content_type, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)",
    [
      Text(attempt.id),
      Text(attempt.storage_id),
      Text(attempt.object_key),
      Int(attachment.size),
      Text(attachment.sha256),
      Text(attachment.content_type),
      Int64(now),
    ],
  )
  |> ignore
  self.db.execute(
    "UPDATE document_attachments SET status = 'ready', object_id = ?, upload_id = NULL WHERE id = ?",
    [Text(attempt.id), Text(attachment.id)],
  )
  |> ignore
  self.db.execute("DELETE FROM attachment_upload_attempts WHERE id = ?", [
    Text(attempt.id),
  ])
  |> ignore
  let ready = self.attachment(user, document_id, attachment.id, now)
  self.db.commit()
  committed = true
  ready
}

///|
pub fn Store::cancel_attachment(
  self : Store,
  user : User,
  document_id : String,
  id : String,
  now : Int64,
) -> Attachment raise {
  guard self.document_access(user, document_id) is Some({ can_edit: true, .. }) else {
    raise AttachmentMissing
  }
  let attachment = self.attachment(user, document_id, id, now)
  let creator = self.db.query(
    "SELECT creator_id FROM document_attachments WHERE id = ?",
    [Text(id)],
  )[0].text(0)
  guard creator == user.id else { raise AttachmentMissing }
  guard attachment.status != "ready" else { raise AttachmentConflict }
  self.db.execute(
    "UPDATE document_attachments SET status = ?, upload_id = NULL WHERE id = ?",
    [
      Text(if attachment.status == "expired" { "expired" } else { "cancelled" }),
      Text(id),
    ],
  )
  |> ignore
  self.attachment(user, document_id, id, now)
}

///|
fn row_attachment_object(row : @moondb.Row) -> AttachmentObject raise {
  {
    id: row.text_by("id"),
    storage_id: row.text_by("storage_id"),
    object_key: row.text_by("object_key"),
    size: row.int_by("size"),
    sha256: row.text_by("sha256"),
    content_type: row.text_by("content_type"),
  }
}

///|
pub fn Store::attachment_content(
  self : Store,
  user : User,
  document_id : String,
  id : String,
  now : Int64,
) -> AttachmentObject raise {
  let attachment = self.attachment(user, document_id, id, now)
  guard attachment.status == "ready" else { raise AttachmentInactive }
  let rows = self.db.query(
    "SELECT o.* FROM attachment_objects o JOIN document_attachments a ON a.object_id = o.id WHERE a.id = ?",
    [Text(id)],
  )
  guard rows.length() == 1 else { raise AttachmentMissing }
  row_attachment_object(rows[0])
}

///|
/// Trusted CDN origins can read only objects already committed as ready.
pub fn Store::attachment_origin_object(
  self : Store,
  storage_id : String,
  object_key : String,
) -> AttachmentObject raise {
  let rows = self.db.query(
    "SELECT o.* FROM attachment_objects o WHERE o.storage_id = ? AND o.object_key = ? AND (EXISTS (SELECT 1 FROM document_attachments a WHERE a.object_id = o.id AND a.status = 'ready' AND NOT EXISTS(SELECT 1 FROM document_trash t WHERE t.document_id=a.document_id)) OR EXISTS (SELECT 1 FROM attachment_images i JOIN document_attachments a ON a.id = i.attachment_id WHERE i.object_id = o.id AND a.status = 'ready' AND NOT EXISTS(SELECT 1 FROM document_trash t WHERE t.document_id=a.document_id)))",
    [Text(storage_id), Text(object_key)],
  )
  guard rows.length() == 1 else { raise AttachmentMissing }
  row_attachment_object(rows[0])
}

///|
/// Abandoned attempt records survive crashes and document deletion. Only these
/// uncommitted keys can be collected; ready objects have no automatic GC yet.
pub fn Store::expired_attachment_attempts(
  self : Store,
  now : Int64,
  storage_id? : String,
) -> Array[AttachmentAttempt] raise {
  let (query, values) : (String, Array[@moondb.Value]) = match storage_id {
    Some(id) =>
      (
        "SELECT t.* FROM attachment_upload_attempts t WHERE t.expires_at <= ? AND t.storage_id = ? AND NOT EXISTS (SELECT 1 FROM attachment_objects o WHERE o.storage_id = t.storage_id AND o.object_key = t.object_key) ORDER BY t.expires_at, t.rowid LIMIT 100",
        [Int64(now - 3600L), Text(id)],
      )
    None =>
      (
        "SELECT t.* FROM attachment_upload_attempts t WHERE t.expires_at <= ? AND NOT EXISTS (SELECT 1 FROM attachment_objects o WHERE o.storage_id = t.storage_id AND o.object_key = t.object_key) ORDER BY t.expires_at, t.rowid LIMIT 100",
        [Int64(now - 3600L)],
      )
  }
  self.db
  .query(query, values)
  .map(row => {
    id: row.text_by("id"),
    attachment_id: row.text_by("attachment_id"),
    storage_id: row.text_by("storage_id"),
    object_key: row.text_by("object_key"),
  })
}

///|
pub fn Store::release_attachment_attempt(
  self : Store,
  id : String,
  now : Int64,
) -> Unit raise {
  self.db.execute(
    "UPDATE document_attachments SET upload_id = NULL WHERE upload_id = ?",
    [Text(id)],
  )
  |> ignore
  // Keep the object key for delayed cleanup in case an upstream write completed
  // after a disconnected or cancelled request.
  self.db.execute(
    "UPDATE attachment_upload_attempts SET expires_at = CASE WHEN expires_at < ?1 THEN expires_at ELSE ?1 END WHERE id = ?2",
    [Int64(now), Text(id)],
  )
  |> ignore
}

///|
pub fn Store::forget_attachment_attempt(
  self : Store,
  id : String,
) -> Unit raise {
  self.db.execute("DELETE FROM attachment_upload_attempts WHERE id = ?", [
    Text(id),
  ])
  |> ignore
}

///|
pub fn Attachment::to_json(self : Attachment) -> Json {
  {
    "id": Json(self.id),
    "document_id": Json(self.document_id),
    "filename": Json(self.filename),
    "size": Json(self.size),
    "sha256": Json(self.sha256),
    "content_type": Json(self.content_type),
    "status": Json(self.status),
    "created_at": Json(self.created_at.to_double()),
    "expires_at": Json(self.expires_at.to_double()),
  }
}
