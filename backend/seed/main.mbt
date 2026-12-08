///|
async fn main {
  if @env.get_env_var("OURDOCS_PG_DSN") is Some(_) &&
    @env.get_env_var("OURDOCS_PREVIEW") != Some("1") {
    return
  }
  let path = @env.get_env_var("OURDOCS_DB").unwrap_or(
    "../.preview/ourdocs.sqlite",
  )
  let db = @store.Store::open_configured(path)
  defer db.close()
  let preview_image = match @env.args() {
    [_, "--preview-image", image] if db.needs_seed() =>
      Some(stage_preview_image(db, path, image))
    [_] | [_, "--preview-image", _] => None
    _ => fail("Usage: seed.exe [--preview-image PATH]")
  }
  db.seed(rich_documents=true, preview_image?)
  println("Preview data ready: alice / bob / charlie — Ourdocs123!")
}

///|
/// The bundled PNG is already normalized. Use ordinary private attachment
/// objects and the import lease so interrupted seeds leave recoverable objects.
async fn stage_preview_image(
  db : @store.Store,
  db_path : String,
  path : String,
) -> @store.ImportImage {
  let config = @attachment_storage.Config::load(db_path)
  let store = config.store(config.default_store)
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  let length = file.size()
  guard length >= 24L &&
    length <= config.max_bytes.to_int64() &&
    2L * length <= config.space_bytes else {
    fail("The bundled preview image exceeds attachment limits.")
  }
  let size = length.to_int()
  let bytes = file.read_exactly(size)
  guard @attachment_storage.image_content_type(bytes[:]) == Some("image/png") &&
    bytes[16:24] == b"\x00\x00\x03\xc0\x00\x00\x01\x00"[:] else {
    fail("Invalid bundled preview image.")
  }
  let digest = @crypto.bytes_to_hex_string(@crypto.sha256(bytes))
  let id = @store.new_import_image_id()
  let storage = config.default_store
  db.register_attachment_store(storage, store.identity())
  async fn publish(image : Bool) -> @store.AttachmentObject {
    let attempt = db.track_import_object(
      id,
      storage,
      @attachment_storage.now_seconds(),
    )
    @async.with_timeout(15000, () => {
      store.put(attempt.object_key, path, size, digest, image~)
    })
    {
      id: attempt.id,
      storage_id: storage,
      object_key: attempt.object_key,
      size,
      sha256: digest,
      content_type: "image/png",
    }
  }
  {
    attachment: { attachment_id: id, width: 960, height: 256, },
    filename: "review-flow.png",
    original: publish(false),
    presentation: publish(true),
  }
}
