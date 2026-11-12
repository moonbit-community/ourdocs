///|
pub(all) suberror StorageError {
  InvalidStorageConfig(String)
  StorageUnavailable
  InvalidObjectKey
  CredentialsExpired
}

///|
pub(all) enum Driver {
  Fs(String)
  S3(S3Config)
}

///|
pub(all) struct S3Config {
  endpoint : String
  region : String
  bucket : String
  prefix : String
  path_style : Bool
  credentials_file : String?
  access_key_env : String
  secret_key_env : String
  session_token_env : String
  expires_at_env : String
}

///|
pub(all) enum Delivery {
  Proxy
  S3Signed
  Cloudfront(CloudfrontConfig)
}

///|
pub(all) struct CloudfrontConfig {
  base_url : String
  key_pair_id : String
  private_key_file : String
  openssl : String
  origin_secret : String?
}

///|
pub(all) struct ObjectStore {
  id : String
  driver : Driver
  delivery : Delivery
}

///|
pub(all) struct Config {
  default_store : String
  stores : Map[String, ObjectStore]
  temp_root : String
  max_bytes : Int32
  pending_per_user : Int32
  space_bytes : Int64
  reservation_seconds : Int32
  upload_timeout_seconds : Int32
  url_ttl_seconds : Int32
}

///|
#derive(@json.FromJson)
priv struct RawConfig {
  default_store : String
  stores : Map[String, RawStore]
  temp_root : String?
  max_bytes : Int32?
  pending_per_user : Int32?
  space_bytes : Json?
  reservation_seconds : Int32?
  upload_timeout_seconds : Int32?
  url_ttl_seconds : Int32?
}

///|
#derive(@json.FromJson)
priv struct RawStore {
  driver : String
  root : String?
  endpoint : String?
  region : String?
  bucket : String?
  prefix : String?
  path_style : Bool?
  credentials_file : String?
  access_key_env : String?
  secret_key_env : String?
  session_token_env : String?
  expires_at_env : String?
  delivery : RawDelivery?
}

///|
#derive(@json.FromJson)
priv struct RawDelivery {
  mode : String
  base_url : String?
  key_pair_id : String?
  private_key_file : String?
  openssl : String?
  origin_secret_env : String?
}

///|
fn required(value : String?, field : String) -> String raise {
  guard value is Some(value) && !value.is_empty() else {
    raise InvalidStorageConfig("Missing attachment setting: " + field)
  }
  value
}

///|
fn valid_name(name : String) -> Bool {
  !name.is_empty() &&
  name.length() <= 63 &&
  name.iter().all(ch => ascii_alnum(ch) || ch == '-')
}

///|
fn valid_prefix(prefix : String) -> Bool {
  prefix.is_empty() ||
  (
    !prefix.has_prefix("/") &&
    prefix.has_suffix("/") &&
    prefix.split("/").all(part => part != "." && part != "..") &&
    prefix
    .iter()
    .all(ch => {
      ascii_alnum(ch) || ch == '-' || ch == '_' || ch == '/' || ch == '.'
    })
  )
}

///|
/// Only configured HTTP origins are used. Credentials, query strings, fragments,
/// percent escapes and wildcard resources are never accepted in origin URLs.
fn parse_base_url(url : String, allow_path : Bool) -> (String, String) raise {
  let rest = if url.has_prefix("https://") {
    url[8:]
  } else if url.has_prefix("http://") {
    url[7:]
  } else {
    raise InvalidStorageConfig("Attachment URLs require http or https.")
  }
  guard rest
    .iter()
    .all(ch => {
      ascii_alnum(ch) ||
      ch == '-' ||
      ch == '.' ||
      ch == ':' ||
      ch == '/' ||
      ch == '_'
    }) else {
    raise InvalidStorageConfig("Invalid attachment origin URL.")
  }
  let slash = rest.find("/").unwrap_or(rest.length())
  let host = rest[:slash].to_owned()
  let path = rest[slash:].trim_end(chars="/").to_owned()
  guard !host.is_empty() &&
    (!host.contains(":") || host.split(":").count() == 2) &&
    (allow_path || path.is_empty()) &&
    path.split("/").all(part => part != "." && part != "..") else {
    raise InvalidStorageConfig("Invalid attachment origin URL.")
  }
  if url.has_prefix("http://") &&
    !(host.has_prefix("localhost:") ||
    host.has_prefix("127.0.0.1:") ||
    host == "localhost" ||
    host == "127.0.0.1") {
    raise InvalidStorageConfig(
      "Attachment origins require HTTPS except on loopback.",
    )
  }
  (host, path)
}

///|
fn config_from_json(json : Json, fallback_root : String) -> Config raise {
  let raw : RawConfig = @json.from_json(json) catch {
    _ => raise InvalidStorageConfig("Invalid attachment configuration JSON.")
  }
  let stores : Map[String, ObjectStore] = Map([])
  guard raw.stores.length() > 0 && raw.stores.length() <= 16 else {
    raise InvalidStorageConfig("Configure 1 to 16 attachment stores.")
  }
  for id, raw_store in raw.stores {
    guard valid_name(id) else {
      raise InvalidStorageConfig("Invalid attachment store identifier.")
    }
    let driver : Driver = match raw_store.driver {
      "fs" => Fs(required(raw_store.root, "root"))
      "s3" => {
        let endpoint = required(raw_store.endpoint, "endpoint")
          .trim_end(chars="/")
          .to_owned()
        let _ = parse_base_url(endpoint, false)
        let region = required(raw_store.region, "region")
        let bucket = required(raw_store.bucket, "bucket")
        let prefix = raw_store.prefix.unwrap_or("")
        guard valid_name(region) && valid_bucket(bucket) && valid_prefix(prefix) else {
          raise InvalidStorageConfig("Invalid S3 region, bucket or prefix.")
        }
        S3({
          endpoint,
          region,
          bucket,
          prefix,
          path_style: raw_store.path_style.unwrap_or(true),
          credentials_file: raw_store.credentials_file,
          access_key_env: raw_store.access_key_env.unwrap_or(
            "AWS_ACCESS_KEY_ID",
          ),
          secret_key_env: raw_store.secret_key_env.unwrap_or(
            "AWS_SECRET_ACCESS_KEY",
          ),
          session_token_env: raw_store.session_token_env.unwrap_or(
            "AWS_SESSION_TOKEN",
          ),
          expires_at_env: raw_store.expires_at_env.unwrap_or(
            "AWS_CREDENTIALS_EXPIRES_AT",
          ),
        })
      }
      _ => raise InvalidStorageConfig("Unknown attachment storage driver.")
    }
    let delivery : Delivery = match raw_store.delivery {
      None | Some({ mode: "proxy", .. }) => Proxy
      Some({ mode: "s3_signed", .. }) => {
        guard driver is S3(_) else {
          raise InvalidStorageConfig("s3_signed delivery requires S3 storage.")
        }
        S3Signed
      }
      Some(raw) if raw.mode == "cloudfront" => {
        let base_url = required(raw.base_url, "base_url")
          .trim_end(chars="/")
          .to_owned()
        let _ = parse_base_url(base_url, true)
        let key_pair_id = required(raw.key_pair_id, "key_pair_id")
        guard valid_name(key_pair_id) else {
          raise InvalidStorageConfig("Invalid CloudFront key pair identifier.")
        }
        let origin_secret = match raw.origin_secret_env {
          Some(name) =>
            Some(
              required(
                @env.get_env_var(name),
                "CDN origin secret environment variable",
              ),
            )
          None => None
        }
        if driver is Fs(_) &&
          origin_secret.map(s => s.length() >= 32) != Some(true) {
          raise InvalidStorageConfig(
            "FS CDN delivery requires an origin secret of at least 32 characters.",
          )
        }
        let openssl = raw.openssl.unwrap_or("/usr/bin/openssl")
        guard openssl.has_prefix("/") else {
          raise InvalidStorageConfig(
            "The OpenSSL executable path must be absolute.",
          )
        }
        Cloudfront({
          base_url,
          key_pair_id,
          private_key_file: required(raw.private_key_file, "private_key_file"),
          openssl,
          origin_secret,
        })
      }
      _ => raise InvalidStorageConfig("Unknown attachment delivery mode.")
    }
    stores[id] = { id, driver, delivery, }
  }
  let config : Config = {
    default_store: raw.default_store,
    stores,
    temp_root: raw.temp_root.unwrap_or(fallback_root + "/tmp"),
    max_bytes: raw.max_bytes.unwrap_or(10485760),
    pending_per_user: raw.pending_per_user.unwrap_or(32),
    space_bytes: match raw.space_bytes {
      Some(value) => json_integer(value)
      None => 1073741824L
    },
    reservation_seconds: raw.reservation_seconds.unwrap_or(86400),
    upload_timeout_seconds: raw.upload_timeout_seconds.unwrap_or(120),
    url_ttl_seconds: raw.url_ttl_seconds.unwrap_or(120),
  }
  guard stores.contains(config.default_store) &&
    config.max_bytes > 0 &&
    config.max_bytes <= 104857600 &&
    config.pending_per_user > 0 &&
    config.pending_per_user <= 1000 &&
    config.space_bytes >= config.max_bytes.to_int64() &&
    config.space_bytes <= 1099511627776L &&
    config.reservation_seconds >= 60 &&
    config.reservation_seconds <= 604800 &&
    config.upload_timeout_seconds >= 5 &&
    config.upload_timeout_seconds <= 600 &&
    config.url_ttl_seconds >= 30 &&
    config.url_ttl_seconds <= 3600 else {
    raise InvalidStorageConfig(
      "Attachment limits or default store are invalid.",
    )
  }
  config
}

///|
pub async fn Config::load(db_path : String) -> Config {
  let parent = match db_path.rev_find("/") {
    Some(index) => if index == 0 { "/" } else { db_path[:index].to_owned() }
    None => "."
  }
  let fallback_root = parent + "/attachments"
  let json : Json = match @env.get_env_var("OURDOCS_ATTACHMENTS_CONFIG") {
    Some(path) =>
      @json.parse(@fs.read_file(path).text()) catch {
        _ =>
          raise InvalidStorageConfig(
            "Cannot read attachment configuration JSON.",
          )
      }
    None =>
      {
        "default_store": "local",
        "stores": { "local": { "driver": "fs", "root": Json(fallback_root) } },
      }
  }
  let config = config_from_json(json, fallback_root)
  durable_mkdir(config.temp_root)
  let stores : Map[String, ObjectStore] = Map([])
  for id, store in config.stores {
    let driver = match store.driver {
      Fs(root) => {
        durable_mkdir(root)
        let root = @fs.realpath(root)
        durable_mkdir(root + "/objects")
        Fs(root)
      }
      other => other
    }
    if store.delivery is Cloudfront(cloudfront) {
      let _ = cloudfront.sign(
        "https://validation.invalid/object",
        now_seconds() + 60L,
      )
    }
    stores[id] = { ..store, driver, }
  }
  { ..config, stores, temp_root: @fs.realpath(config.temp_root), }
}

///|
pub fn ObjectStore::identity(self : ObjectStore) -> String {
  let parts : Array[String] = match self.driver {
    Fs(root) => ["fs", root]
    S3(s3) =>
      [
        "s3",
        s3.endpoint,
        s3.region,
        s3.bucket,
        s3.prefix,
        s3.path_style.to_string(),
      ]
  }
  Json(parts).stringify()
}

///|
pub fn now_seconds() -> Int64 {
  @async.now() / 1000L
}

///|
pub fn valid_object_key(key : String) -> Bool {
  key.length() == 72 &&
  key.has_prefix("objects/") &&
  key[8:].iter().all(ch => ch.is_ascii_digit() || (ch >= 'a' && ch <= 'f'))
}

///|
pub fn Config::store(self : Config, id : String) -> ObjectStore raise {
  guard self.stores.get(id) is Some(store) else { raise StorageUnavailable }
  store
}

///|
fn json_integer(value : Json) -> Int64 raise {
  guard value is Number(value, ..) &&
    value >= 0 &&
    value <= 9007199254740991.0 &&
    value == value.to_int64().to_double() else {
    raise InvalidStorageConfig(
      "Attachment integers must be exact nonnegative JSON numbers.",
    )
  }
  value.to_int64()
}

///|
fn ascii_alnum(ch : Char) -> Bool {
  ch.is_ascii_digit() || (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z')
}

///|
fn valid_bucket(bucket : String) -> Bool {
  bucket.length() >= 3 &&
  bucket.length() <= 63 &&
  !bucket.has_prefix(".") &&
  !bucket.has_prefix("-") &&
  !bucket.has_suffix(".") &&
  !bucket.has_suffix("-") &&
  !bucket.contains("..") &&
  bucket
  .iter()
  .all(ch => {
    ch.is_ascii_digit() || (ch >= 'a' && ch <= 'z') || ch == '-' || ch == '.'
  })
}

///|
/// Synchronize only links created by this startup. Existing ancestors can live
/// on read-only mounts under the service's ProtectSystem policy.
async fn durable_mkdir(path : String) -> Unit {
  let created : Array[String] = []
  let mut current = path.trim_end(chars="/").to_owned()
  while !current.is_empty() && !@fs.exists(current) {
    created.push(current)
    current = directory_parent(current)
  }
  @fs.mkdir(path, permission=0o700, recursive=true, allow_exist=true)
  for directory in created {
    let parent = @fs.open(directory_parent(directory), mode=ReadOnly)
    defer parent.close()
    parent.sync()
  }
}

///|
fn directory_parent(path : String) -> String {
  match path.rev_find("/") {
    Some(0) => "/"
    Some(index) => path[:index].to_owned()
    None => "."
  }
}
