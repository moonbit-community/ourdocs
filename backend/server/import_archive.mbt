///|
#derive(FromJson)
priv struct DocumentArchiveEntry {
  year : String
  extension : String
  sha256 : String
}

///|
#derive(FromJson)
priv struct DocumentArchiveDestination {
  space_id : String
  owner_id : String
  folder_name : String
  entries : Map[String, DocumentArchiveEntry]
}

///|
async fn archive_file(path : String, limit : Int32) -> Bytes {
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  let data = @buffer.Buffer()
  while file.read_some(max_len=65536) is Some(chunk) {
    guard chunk.length() <= limit - data.length() else {
      raise @transfer.TooLarge
    }
    data.write_bytesview(chunk[:])
  }
  data.to_bytes()
}

///|
async fn archive_package(
  directory : String,
  id : String,
  entry : DocumentArchiveEntry,
) -> Bytes {
  guard !id.is_empty() &&
    id.length() <= 240 &&
    id
    .iter()
    .all(ch => {
      ch.is_ascii_alphabetic() || ch.is_ascii_digit() || ch == '_' || ch == '-'
    }) &&
    entry.year.length() == 4 &&
    entry.year.iter().all(ch => ch.is_ascii_digit()) &&
    (entry.extension == ".zip" || entry.extension == ".md") else {
    raise @store.TransferInvalid
  }
  let limit = if entry.extension == ".zip" {
    @transfer.archive_limit
  } else {
    @transfer.markdown_limit
  }
  let bytes = archive_file(directory + "/" + id + entry.extension, limit)
  guard transfer_digest(bytes[:]) == entry.sha256 else {
    raise @store.TransferConflict
  }
  bytes
}

///|
fn archive_request(parts : Array[String]) -> String {
  let input = @utf8.encode(@json.to_json(parts).stringify())
  transfer_digest(input[:])[:32].to_owned()
}

///|
/// Invoke from a maintenance shell with the same environment as the server.
async fn import_archive(
  db : @store.Store,
  db_path : String,
  directory : String,
  apply~ : Bool,
) -> Unit {
  guard @env.get_env_var("OURDOCS_DB") == Some(db_path) && !db_path.is_empty() else {
    fail("Set OURDOCS_DB to the destination database.")
  }
  let destination : DocumentArchiveDestination = @json.from_json(
    @json.parse(
      @utf8.decode(archive_file(directory + "/destination.json", 1024 * 1024)),
    ),
  )
  let archive : @store.CommentImportArchive = @json.from_json(
    @json.parse(
      @utf8.decode(archive_file(directory + "/comments.json", 16 * 1024 * 1024)),
    ),
  )
  let space = destination.space_id
  let owner = destination.owner_id
  let user = db.migration_space_owner(space, owner)
  let attachments = AttachmentService::new(db, db_path)
  let seen : Set[String] = Set([])
  let mut images = 0
  guard archive.documents.length() == destination.entries.length() &&
    !archive.documents.is_empty() else {
    raise @store.TransferInvalid
  }
  for document in archive.documents {
    guard !seen.contains(document.id) &&
      destination.entries.get(document.id) is Some(entry) &&
      @store.valid_import_title(document.title) else {
      raise @store.TransferInvalid
    }
    let bytes = archive_package(directory, document.id, entry)
    images += attachments.import_plan(document.title + entry.extension, bytes).images.length()
    seen.insert(document.id)
  }
  if !apply {
    let result : Json = {
      "applied": Json(false),
      "documents": Json(archive.documents.length()),
      "images": Json(images),
    }
    println(result.stringify())
    return
  }
  let source = archive.source
  let root_request = archive_request([
    "folder",
    source,
    space,
    destination.folder_name,
  ])
  let root = db.create_folder(
    user,
    space,
    None,
    destination.folder_name,
    root_request,
  )
  guard root.name == destination.folder_name && root.parent_id is None else {
    raise @store.TransferConflict
  }
  let folders : Map[String, String] = Map([])
  let order : Map[String, Array[String]] = Map([])
  let documents : Map[String, String] = Map([])
  let mut created = 0
  for document in archive.documents {
    let entry = destination.entries[document.id]
    let folder = match folders.get(entry.year) {
      Some(folder) => folder
      None => {
        let request = archive_request([
          "folder",
          source,
          space,
          root.id,
          entry.year,
        ])
        let folder = db.create_folder(
          user,
          space,
          Some(root.id),
          entry.year,
          request,
        )
        guard folder.name == entry.year && folder.parent_id == Some(root.id) else {
          raise @store.TransferConflict
        }
        folders[entry.year] = folder.id
        order[folder.id] = []
        folder.id
      }
    }
    let bytes = archive_package(directory, document.id, entry)
    let request = archive_request(["document", source, space, document.id])
    let (saved, is_new) = attachments.commit_document_import(
      user,
      space,
      Some(folder),
      document.title,
      request,
      document.title + entry.extension,
      bytes,
      entry.sha256,
      () => db.migration_space_owner(space, owner) |> ignore,
    )
    guard db.document_folder(user, saved.id) == Some(folder) else {
      raise @store.TransferConflict
    }
    documents[document.id] = saved.id
    order[folder].push(saved.id)
    if is_new {
      created += 1
    }
  }
  let comments = db.import_comments(
    archive,
    { space_id: space, owner_id: owner, documents, },
    apply=true,
  )
  for folder, ids in order {
    db.reorder_documents(user, space, ids, scope=FolderOrder(Some(folder)))
  }
  let result : Json = {
    "applied": Json(true),
    "folder": Json(root.id),
    "folders": @json.to_json(folders),
    "documents": @json.to_json(documents),
    "created": Json(created),
    "images": Json(images),
    "comments": @json.to_json(comments),
  }
  println(result.stringify())
}
