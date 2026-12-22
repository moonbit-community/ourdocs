///|
pub(all) suberror UploadError {
  UploadTooLarge
  UploadInvalid
}

///|
pub fn image_content_type(prefix : BytesView) -> String? {
  if prefix.length() >= 8 && prefix[:8] == b"\x89PNG\r\n\x1a\n"[:] {
    Some("image/png")
  } else if prefix.length() >= 3 && prefix[:3] == b"\xff\xd8\xff"[:] {
    Some("image/jpeg")
  } else if prefix.length() >= 12 &&
    prefix[:4] == b"RIFF"[:] &&
    prefix[8:12] == b"WEBP"[:] {
    Some("image/webp")
  } else {
    None
  }
}

///|
/// Stream to a private staging file with bounded memory even for chunked input.
/// Magic bytes are a download policy, not proof that an image can be decoded.
pub async fn receive(
  reader : &@binary_io.BinaryReader,
  path : String,
  max_bytes : Int32,
  expected_size : Int32,
  sha256 : String,
  content_type : String,
) -> Unit {
  let file = @fs.create(path, allow_existing=false, permission=0o600)
  defer file.close()
  let digest = @crypto.SHA256::new()
  let prefix = @buffer.Buffer()
  let mut size = 0
  while reader.read() is Some(chunk) {
    if chunk.length() > max_bytes - size ||
      chunk.length() > expected_size - size {
      raise UploadTooLarge
    }
    if prefix.length() < 12 {
      let count = if chunk.length() < 12 - prefix.length() {
        chunk.length()
      } else {
        12 - prefix.length()
      }
      prefix.write_bytesview(chunk[:count])
    }
    size += chunk.length()
    digest.update(chunk)
    file.write(chunk)
  }
  guard size == expected_size &&
    @crypto.bytes_to_hex_string(digest.finalize()) == sha256 &&
    (if content_type == "application/octet-stream" {
      image_content_type(prefix.to_bytes()) is None
    } else {
      image_content_type(prefix.to_bytes()) == Some(content_type)
    }) else {
    raise UploadInvalid
  }
}

///|
async fn fs_publish(root : String, key : String, path : String) -> Unit {
  let input = @fs.open(path, mode=ReadOnly)
  defer input.close()
  let output = @fs.create(
    root + "/" + key,
    allow_existing=false,
    permission=0o600,
  )
  defer output.close()
  output.write_reader(input)
  output.sync()
  // Durability includes the directory entry, not only the newly written file.
  let parent = @fs.open(root + "/objects", mode=ReadOnly)
  defer parent.close()
  parent.sync()
}

///|
async fn S3Config::put(
  self : S3Config,
  key : String,
  path : String,
  size : Int32,
  sha256 : String,
  content_type : String,
) -> Unit {
  let (origin, request_path, headers) = self.authorize(
    "PUT",
    key,
    sha256,
    now_seconds(),
  )
  headers["Content-Length"] = size.to_string()
  headers["Content-Type"] = content_type
  headers["Content-Disposition"] = if content_type == "image/png" {
    "inline"
  } else {
    "attachment"
  }
  headers["Cache-Control"] = "private, no-store"
  let client = @http.Client(origin)
  defer client.close()
  client.request(Put, request_path, extra_headers=headers)
  let input = @fs.open(path, mode=ReadOnly)
  defer input.close()
  client.write_reader(input)
  let response = client.end_request()
  guard response.code == 200 else { raise StorageUnavailable }
  // Verify the committed object's metadata before the database acknowledges it.
  let (origin, request_path, headers) = self.authorize(
    "HEAD",
    key,
    hash_hex(""),
    now_seconds(),
  )
  let client = @http.Client(origin)
  defer client.close()
  client.request(Head, request_path, extra_headers=headers)
  let response = client.end_request()
  guard response.code == 200 &&
    response.headers.get("Content-Length") == Some(size.to_string()) &&
    response.headers.get("x-amz-meta-sha256") == Some(sha256) else {
    raise StorageUnavailable
  }
}

///|
pub async fn ObjectStore::put(
  self : ObjectStore,
  key : String,
  path : String,
  size : Int32,
  sha256 : String,
  image~ : Bool = false,
) -> Unit {
  guard valid_object_key(key) else { raise InvalidObjectKey }
  try {
    guard @fs.file_size(path) == size.to_int64() else {
      raise StorageUnavailable
    }
    match self.driver {
      Fs(root) => fs_publish(root, key, path)
      S3(s3) =>
        s3.put(
          key,
          path,
          size,
          sha256,
          if image {
            "image/png"
          } else {
            "application/octet-stream"
          },
        )
    }
  } catch {
    _ => raise StorageUnavailable
  }
}

///|
pub async fn ObjectStore::read(
  self : ObjectStore,
  key : String,
  size : Int32,
  consume : async (&@io.Reader) -> Unit,
) -> Unit {
  guard valid_object_key(key) else { raise InvalidObjectKey }
  match self.driver {
    Fs(root) => {
      let file = @fs.open(root + "/" + key, mode=ReadOnly) catch {
        _ => raise StorageUnavailable
      }
      defer file.close()
      guard file.size() == size.to_int64() else { raise StorageUnavailable }
      consume(file)
    }
    S3(s3) => {
      let (origin, path, headers) = s3.authorize(
        "GET",
        key,
        hash_hex(""),
        now_seconds(),
      )
      let client = @http.Client(origin) catch { _ => raise StorageUnavailable }
      defer client.close()
      client.request(Get, path, extra_headers=headers)
      let response = client.end_request()
      guard response.code == 200 &&
        response.headers.get("Content-Length") == Some(size.to_string()) else {
        raise StorageUnavailable
      }
      consume(client)
    }
  }
}

///|
pub async fn ObjectStore::delete(self : ObjectStore, key : String) -> Unit {
  guard valid_object_key(key) else { raise InvalidObjectKey }
  try {
    match self.driver {
      Fs(root) => {
        let path = root + "/" + key
        if @fs.exists(path) {
          @fs.remove(path)
        }
      }
      S3(s3) => {
        let (origin, path, headers) = s3.authorize(
          "DELETE",
          key,
          hash_hex(""),
          now_seconds(),
        )
        let client = @http.Client(origin)
        defer client.close()
        client.request(Delete, path, extra_headers=headers)
        let response = client.end_request()
        guard response.code == 204 || response.code == 404 else {
          raise StorageUnavailable
        }
      }
    }
  } catch {
    _ => raise StorageUnavailable
  }
}

///|
pub async fn Config::clean_staging(self : Config, now : Int64) -> Unit {
  for name in @fs.readdir(self.temp_root) {
    if name.length() == 32 &&
      name.iter().all(ch => ch.is_ascii_digit() || (ch >= 'a' && ch <= 'f')) {
      let path = self.temp_root + "/" + name
      if @fs.kind(path, follow_symlink=false) is Regular &&
        @fs.mtime(path).0 < now - 3600L {
        @fs.remove(path)
      }
    }
  }
}

///|
pub fn new_staging_name() -> String {
  guard @env.rand(16) is Some(bytes) else {
    abort("secure randomness unavailable")
  }
  @crypto.bytes_to_hex_string(bytes)
}
