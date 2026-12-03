///|
fn test_s3() -> S3Config {
  {
    endpoint: "https://s3.example.com",
    region: "us-east-1",
    bucket: "test-bucket",
    prefix: "private/",
    path_style: true,
    credentials_file: None,
    access_key_env: "AWS_ACCESS_KEY_ID",
    secret_key_env: "AWS_SECRET_ACCESS_KEY",
    session_token_env: "AWS_SESSION_TOKEN",
    expires_at_env: "AWS_CREDENTIALS_EXPIRES_AT",
  }
}

///|
test "attachment configuration supplies defaults and rejects unsafe combinations" {
  let minimal : Json = {
    "default_store": "local",
    "stores": { "local": { "driver": "fs", "root": "/private/attachments" } },
  }
  let config = config_from_json(minimal, "/fallback")
  assert_eq(config.max_bytes, 10485760)
  assert_eq(config.space_bytes, 1073741824L)
  assert_eq(config.temp_root, "/fallback/tmp")
  assert_true(config.store("local").delivery is Proxy)
  let invalid_configs : Array[Json] = [
    {
      "default_store": "missing",
      "stores": { "local": { "driver": "fs", "root": "/tmp/store" } },
    },
    {
      "default_store": "local",
      "stores": {
        "local": {
          "driver": "fs",
          "root": "/tmp/store",
          "delivery": { "mode": "s3_signed" },
        },
      },
    },
    {
      "default_store": "local",
      "stores": {
        "local": {
          "driver": "fs",
          "root": "/tmp/store",
          "delivery": {
            "mode": "cloudfront",
            "base_url": "https://cdn.example.com",
            "key_pair_id": "KEY",
            "private_key_file": "/private/key",
          },
        },
      },
    },
    {
      "default_store": "local",
      "max_bytes": -1,
      "stores": { "local": { "driver": "fs", "root": "/tmp/store" } },
    },
  ]
  for json in invalid_configs {
    assert_true(
      try {
        config_from_json(json, "/fallback") |> ignore
        false
      } catch {
        InvalidStorageConfig(_) => true
        _ => false
      },
    )
  }
  for
    url in [
      "http://s3.example.com", "https://key:secret@s3.example.com", "https://s3.example.com?public=1",
      "https://s3.example.com/#fragment", "https://cdn.example.com/../private", "https://cdn.example.com/*",
    ] {
    assert_true(
      try {
        parse_base_url(url, true) |> ignore
        false
      } catch {
        InvalidStorageConfig(_) => true
        _ => false
      },
    )
  }
}

///|
test "object keys and signatures preserve exact resource identities" {
  let key = "objects/" + "a".repeat(64)
  assert_true(valid_object_key(key))
  for
    invalid in [
      "../secret",
      "objects/../../secret",
      "objects/" + "a".repeat(63),
      key + "?x",
      "objects/" + "A".repeat(64),
    ] {
    assert_false(valid_object_key(invalid))
  }
  assert_eq(encode_uri("a b/+中文"), "a%20b%2F%2B%E4%B8%AD%E6%96%87")
  assert_eq(encode_uri("a b/+", keep_slash=true), "a%20b/%2B")
  let (day, stamp) = date_stamp(0L)
  assert_eq(day, "19700101")
  assert_eq(stamp, "19700101T000000Z")
  let s3 = test_s3()
  let (origin, host, path) = s3.location(key)
  assert_eq(origin, "https://s3.example.com")
  assert_eq(host, "s3.example.com")
  assert_eq(path, "/test-bucket/private/" + key)
  let virtual_host = { ..s3, path_style: false, }
  assert_eq(virtual_host.location(key).0, "https://test-bucket.s3.example.com")
  assert_eq(
    cloudfront_policy("https://cdn.example.com/object", 123L),
    "{\"Statement\":[{\"Resource\":\"https://cdn.example.com/object\",\"Condition\":{\"DateLessThan\":{\"AWS:EpochTime\":123}}}]}",
  )
}

///|
async test "FS storage publishes immutable bytes and supports authorized proxy access" {
  let root = @fs.tmpdir(prefix="ourdocs-attachments")
  defer @fs.rmdir(root, recursive=true)
  @fs.mkdir(root + "/objects")
  let path = root + "/input"
  let bytes = b"\x89PNG\r\n\x1a\nhello"
  @fs.write_file(path, bytes)
  let store : ObjectStore = { id: "local", driver: Fs(root), delivery: Proxy, }
  let key = "objects/" + "1".repeat(64)
  let sha256 = @crypto.bytes_to_hex_string(@crypto.sha256(bytes))
  store.put(key, path, bytes.length(), sha256)
  store.read(key, bytes.length(), reader => {
    assert_eq(reader.read_all().binary(), bytes)
  })
  assert_true(
    try {
      store.put(key, path, bytes.length(), sha256)
      false
    } catch {
      StorageUnavailable => true
      _ => false
    },
  )
  let access = store.access(key, "/authorized/content", 120, 1000L)
  assert_eq(access.url, "/authorized/content")
  assert_true(access.expires_at is None)
  assert_true(
    try {
      store.read("../input", bytes.length(), _ => ())
      false
    } catch {
      InvalidObjectKey => true
      _ => false
    },
  )
  store.delete(key)
  store.delete(key)
  assert_false(@fs.exists(root + "/" + key))
}

///|
async test "streaming uploads enforce actual size digest and file signature" {
  let root = @fs.tmpdir(prefix="ourdocs-attachment-input")
  defer @fs.rmdir(root, recursive=true)
  let bytes = b"\x89PNG\r\n\x1a\nhello"
  let digest = @crypto.bytes_to_hex_string(@crypto.sha256(bytes))
  let input = @binary_io.MemoryReader(writer => {
    writer.write(bytes[:2])
    writer.write(bytes[2:])
  })
  defer input.close()
  receive(input, root + "/valid", 100, bytes.length(), digest, "image/png")
  let oversized = @binary_io.MemoryReader(writer => writer.write(bytes))
  defer oversized.close()
  assert_true(
    try {
      receive(oversized, root + "/oversized", 8, 8, digest, "image/png")
      false
    } catch {
      UploadTooLarge => true
      _ => false
    },
  )
  let truncated = @binary_io.MemoryReader(writer => writer.write(bytes[:4]))
  defer truncated.close()
  assert_true(
    try {
      receive(
        truncated,
        root + "/truncated",
        100,
        bytes.length(),
        digest,
        "image/png",
      )
      false
    } catch {
      UploadInvalid => true
      _ => false
    },
  )
  let corrupt = @binary_io.MemoryReader(writer => writer.write(bytes))
  defer corrupt.close()
  assert_true(
    try {
      receive(
        corrupt,
        root + "/corrupt",
        100,
        bytes.length(),
        "0".repeat(64),
        "image/png",
      )
      false
    } catch {
      UploadInvalid => true
      _ => false
    },
  )
  assert_eq(
    image_content_type(b"<svg xmlns='http://www.w3.org/2000/svg'>"),
    None,
  )
  assert_eq(image_content_type(b"\xff\xd8\xfftest"), Some("image/jpeg"))
  assert_eq(image_content_type(b"RIFF0000WEBP"), Some("image/webp"))
}

///|
async test "rotated STS credential files clamp access expiration and reject expired credentials" {
  let root = @fs.tmpdir(prefix="ourdocs-attachment-sts")
  defer @fs.rmdir(root, recursive=true)
  let path = root + "/credentials.json"
  let s3 = { ..test_s3(), credentials_file: Some(path), }
  let store : ObjectStore = { id: "s3", driver: S3(s3), delivery: S3Signed, }
  let key = "objects/" + "1".repeat(64)
  @fs.write_file(
    path, "{\"access_key_id\":\"TESTKEY\",\"secret_access_key\":\"test-secret\",\"session_token\":\"test/token+\",\"expires_at\":1050}",
  )
  let access = store.access(key, "/unused", 120, 1000L)
  assert_eq(access.expires_at, Some(1050L))
  assert_eq(access.refresh_after, Some(1025L))
  assert_true(access.url.contains("X-Amz-Expires=50"))
  assert_true(access.url.contains("X-Amz-Security-Token=test%2Ftoken%2B"))
  @fs.write_file(
    path, "{\"access_key_id\":\"ROTATED\",\"secret_access_key\":\"test-secret\",\"expires_at\":2000}",
  )
  assert_true(
    store.access(key, "/unused", 120, 1000L).url.contains(
      "X-Amz-Credential=ROTATED%2F",
    ),
  )
  assert_true(
    try {
      store.access(key, "/unused", 120, 2000L) |> ignore
      false
    } catch {
      CredentialsExpired => true
      _ => false
    },
  )
}

///|
test "S3 canonical query uses byte lexical order instead of string shortlex order" {
  let credentials : Credentials = {
    access_key: "TESTKEY",
    secret_key: "test-secret",
    session_token: None,
    expires_at: None,
  }
  let url = s3_presign(
    test_s3(),
    credentials,
    "objects/" + "1".repeat(64),
    0L,
    120,
  )
  assert_true(
    url.contains("?X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Credential="),
  )
  assert_true(
    url.contains(
      "&X-Amz-Date=19700101T000000Z&X-Amz-Expires=120&X-Amz-SignedHeaders=host&response-cache-control=",
    ),
  )
}
