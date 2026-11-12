///|
priv struct Credentials {
  access_key : String
  secret_key : String
  session_token : String?
  expires_at : Int64?
}

///|
#derive(@json.FromJson)
priv struct CredentialFile {
  access_key_id : String
  secret_access_key : String
  session_token : String?
  expires_at : Json?
}

///|
async fn S3Config::credentials(self : S3Config, now : Int64) -> Credentials {
  let credentials : Credentials = match self.credentials_file {
    Some(path) => {
      let file : CredentialFile = @json.from_json(
        @json.parse(@fs.read_file(path).text()),
      ) catch {
        _ => raise StorageUnavailable
      }
      {
        access_key: file.access_key_id,
        secret_key: file.secret_access_key,
        session_token: file.session_token,
        expires_at: match file.expires_at {
          Some(value) => Some(json_integer(value))
          None => None
        },
      }
    }
    None => {
      let expires_at = match @env.get_env_var(self.expires_at_env) {
        Some(value) =>
          Some(
            @string.parse_int64(value) catch {
              _ => raise StorageUnavailable
            },
          )
        None => None
      }
      {
        access_key: required(
          @env.get_env_var(self.access_key_env),
          "S3 access key",
        ),
        secret_key: required(
          @env.get_env_var(self.secret_key_env),
          "S3 secret key",
        ),
        session_token: @env.get_env_var(self.session_token_env),
        expires_at,
      }
    }
  }
  guard !credentials.access_key.is_empty() &&
    !credentials.secret_key.is_empty() &&
    credentials.access_key
    .iter()
    .all(ch => {
      ch.is_ascii_digit() ||
      (ch >= 'a' && ch <= 'z') ||
      (ch >= 'A' && ch <= 'Z')
    }) else {
    raise StorageUnavailable
  }
  // STS credentials must declare their expiration so the API never promises a
  // URL lifetime longer than the credentials used to sign it.
  if credentials.session_token is Some(token) {
    guard !token.is_empty() && credentials.expires_at is Some(_) else {
      raise StorageUnavailable
    }
  }
  if credentials.expires_at is Some(expiration) && expiration <= now + 5L {
    raise CredentialsExpired
  }
  credentials
}

///|
fn encode_uri(value : String, keep_slash~ : Bool = false) -> String {
  let result = StringBuilder()
  let hex = "0123456789ABCDEF"
  for byte in @utf8.encode(value) {
    let n = byte.to_int()
    if (n >= 65 && n <= 90) ||
      (n >= 97 && n <= 122) ||
      (n >= 48 && n <= 57) ||
      n == 45 ||
      n == 46 ||
      n == 95 ||
      n == 126 ||
      (keep_slash && n == 47) {
      result.write_char(n.unsafe_to_char())
    } else {
      result.write_char('%')
      result.write_char(hex[n >> 4].to_int().unsafe_to_char())
      result.write_char(hex[n & 15].to_int().unsafe_to_char())
    }
  }
  result.to_string()
}

///|
fn hash_hex(value : String) -> String {
  @crypto.bytes_to_hex_string(@crypto.sha256(@utf8.encode(value)))
}

///|
fn hmac(key : BytesView, value : String) -> Bytes {
  @crypto.hmac(@crypto.SHA256::new(), key, @utf8.encode(value)).unsafe_reinterpret_as_bytes()
}

///|
fn date_stamp(now : Int64) -> (String, String) raise {
  let date = @time.unix(now).to_string()
  let day = date[:10].to_owned().replace_all(old="-", new="")
  let stamp = day +
    "T" +
    date[11:19].to_owned().replace_all(old=":", new="") +
    "Z"
  (day, stamp)
}

///|
fn signing_key(
  credentials : Credentials,
  day : String,
  region : String,
) -> Bytes {
  let date = hmac(@utf8.encode("AWS4" + credentials.secret_key), day)
  let region = hmac(date, region)
  let service = hmac(region, "s3")
  hmac(service, "aws4_request")
}

///|
fn S3Config::location(
  self : S3Config,
  key : String,
) -> (String, String, String) raise {
  guard valid_object_key(key) else { raise InvalidObjectKey }
  let (host, _) = parse_base_url(self.endpoint, false)
  let scheme = if self.endpoint.has_prefix("https://") {
    "https://"
  } else {
    "http://"
  }
  if self.path_style {
    (
      self.endpoint,
      host,
      "/" + self.bucket + "/" + encode_uri(self.prefix + key, keep_slash=true),
    )
  } else {
    let host = self.bucket + "." + host
    (scheme + host, host, "/" + encode_uri(self.prefix + key, keep_slash=true))
  }
}

///|
fn s3_presign(
  s3 : S3Config,
  credentials : Credentials,
  key : String,
  now : Int64,
  ttl : Int32,
  image~ : Bool = false,
) -> String raise {
  let (origin, host, path) = s3.location(key)
  let (day, stamp) = date_stamp(now)
  let scope = day + "/" + s3.region + "/s3/aws4_request"
  let params : Array[(String, String)] = [
    ("X-Amz-Algorithm", "AWS4-HMAC-SHA256"),
    ("X-Amz-Credential", credentials.access_key + "/" + scope),
    ("X-Amz-Date", stamp),
    ("X-Amz-Expires", ttl.to_string()),
    ("X-Amz-SignedHeaders", "host"),
    ("response-cache-control", "private, no-store"),
    (
      "response-content-disposition",
      if image {
        "inline"
      } else {
        "attachment"
      },
    ),
    (
      "response-content-type",
      if image {
        "image/png"
      } else {
        "application/octet-stream"
      },
    ),
  ]
  if credentials.session_token is Some(token) {
    params.push(("X-Amz-Security-Token", token))
  }
  params.sort_by((a, b) => a.0[:].lexical_compare(b.0))
  let query = params.map(p => encode_uri(p.0) + "=" + encode_uri(p.1)).join("&")
  let canonical = "GET\n" +
    path +
    "\n" +
    query +
    "\nhost:" +
    host +
    "\n\nhost\nUNSIGNED-PAYLOAD"
  let to_sign = "AWS4-HMAC-SHA256\n" +
    stamp +
    "\n" +
    scope +
    "\n" +
    hash_hex(canonical)
  let signature = @crypto.bytes_to_hex_string(
    hmac(signing_key(credentials, day, s3.region), to_sign),
  )
  origin + path + "?" + query + "&X-Amz-Signature=" + signature
}

///|
async fn S3Config::authorize(
  self : S3Config,
  verb : String,
  key : String,
  sha256 : String,
  now : Int64,
) -> (String, String, @http.Headers) {
  let credentials = self.credentials(now)
  let (origin, host, path) = self.location(key)
  let (day, stamp) = date_stamp(now)
  let headers : @http.Headers = {
    "x-amz-content-sha256": sha256,
    "x-amz-date": stamp,
  }
  let fields : Array[(String, String)] = [
    ("host", host),
    ("x-amz-content-sha256", sha256),
    ("x-amz-date", stamp),
  ]
  if credentials.session_token is Some(token) {
    headers["x-amz-security-token"] = token
    fields.push(("x-amz-security-token", token))
  }
  if verb == "PUT" {
    headers["x-amz-meta-sha256"] = sha256
    fields.push(("x-amz-meta-sha256", sha256))
    headers["If-None-Match"] = "*"
    fields.push(("if-none-match", "*"))
  }
  fields.sort_by((a, b) => a.0[:].lexical_compare(b.0))
  let canonical_headers = fields.map(p => p.0 + ":" + p.1 + "\n").join("")
  let signed_headers = fields.map(p => p.0).join(";")
  let canonical = verb +
    "\n" +
    path +
    "\n\n" +
    canonical_headers +
    "\n" +
    signed_headers +
    "\n" +
    sha256
  let scope = day + "/" + self.region + "/s3/aws4_request"
  let to_sign = "AWS4-HMAC-SHA256\n" +
    stamp +
    "\n" +
    scope +
    "\n" +
    hash_hex(canonical)
  let signature = @crypto.bytes_to_hex_string(
    hmac(signing_key(credentials, day, self.region), to_sign),
  )
  headers["Authorization"] = "AWS4-HMAC-SHA256 Credential=" +
    credentials.access_key +
    "/" +
    scope +
    ", SignedHeaders=" +
    signed_headers +
    ", Signature=" +
    signature
  (origin, path, headers)
}

///|
fn cloudfront_policy(resource : String, expires_at : Int64) -> String {
  // Canonical field order matches the CloudFront canned policy contract.
  "{\"Statement\":[{\"Resource\":" +
  Json(resource).stringify() +
  ",\"Condition\":{\"DateLessThan\":{\"AWS:EpochTime\":" +
  expires_at.to_string() +
  "}}}]}"
}

///|
async fn CloudfrontConfig::sign(
  self : CloudfrontConfig,
  resource : String,
  expires_at : Int64,
) -> String {
  let signature = @async.with_timeout(5000, () => {
    @async.with_task_group() <| group => {
      let (input, writer) = @process.write_to_process()
      defer writer.close()
      group.spawn_bg(() => {
        defer writer.close()
        writer.write(cloudfront_policy(resource, expires_at))
      })
      let (status, output, _) = @process.collect_output(
        self.openssl,
        ["dgst", "-sha256", "-sign", self.private_key_file, "-passin", "pass:"],
        stdin=input,
        inherit_env=false,
      )
      guard status == 0 && output.binary().length() == 256 else {
        raise StorageUnavailable
      }
      output.binary()
    }
  }) catch {
    _ => raise StorageUnavailable
  }
  let encoded = @base64.encode(signature)
    .replace_all(old="+", new="-")
    .replace_all(old="=", new="_")
    .replace_all(old="/", new="~")
  resource +
  "?Expires=" +
  expires_at.to_string() +
  "&Signature=" +
  encoded +
  "&Key-Pair-Id=" +
  self.key_pair_id +
  "&Hash-Algorithm=SHA256"
}

///|
pub(all) struct Access {
  url : String
  expires_at : Int64?
  refresh_after : Int64?
  server_time : Int64
}

///|
pub async fn ObjectStore::access(
  self : ObjectStore,
  key : String,
  proxy_url : String,
  ttl : Int32,
  now : Int64,
  image~ : Bool = false,
) -> Access {
  guard valid_object_key(key) else { raise InvalidObjectKey }
  match self.delivery {
    Proxy =>
      {
        url: proxy_url,
        expires_at: None,
        refresh_after: None,
        server_time: now,
      }
    S3Signed => {
      guard self.driver is S3(s3) else { raise StorageUnavailable }
      let credentials = s3.credentials(now)
      let ttl = match credentials.expires_at {
        Some(expiration) =>
          if expiration - now < ttl.to_int64() {
            (expiration - now).to_int()
          } else {
            ttl
          }
        None => ttl
      }
      guard ttl > 5 else { raise CredentialsExpired }
      {
        url: s3_presign(s3, credentials, key, now, ttl, image~),
        expires_at: Some(now + ttl.to_int64()),
        refresh_after: Some(now + (ttl / 2).to_int64()),
        server_time: now,
      }
    }
    Cloudfront(cdn) => {
      let expiration = now + ttl.to_int64()
      let resource = cdn.base_url + "/" + key
      {
        url: cdn.sign(resource, expiration),
        expires_at: Some(expiration),
        refresh_after: Some(now + (ttl / 2).to_int64()),
        server_time: now,
      }
    }
  }
}

///|
pub fn ObjectStore::allows_origin(
  self : ObjectStore,
  candidate : String,
) -> Bool {
  guard self.driver is Fs(_) &&
    self.delivery is Cloudfront(cdn) &&
    cdn.origin_secret is Some(secret) else {
    return false
  }
  // Compare fixed-size digests to avoid revealing a prefix through comparisons.
  let a = @crypto.sha256(@utf8.encode(secret))
  let b = @crypto.sha256(@utf8.encode(candidate))
  let mut difference = 0
  for i = 0; i < 32; i = i + 1 {
    difference = difference | (a[i].to_int() ^ b[i].to_int())
  }
  difference == 0
}

///|
pub fn Access::to_json(self : Access) -> Json {
  {
    "url": Json(self.url),
    "expires_at": match self.expires_at {
      Some(value) => Json(value.to_double())
      None => Json::null()
    },
    "refresh_after": match self.refresh_after {
      Some(value) => Json(value.to_double())
      None => Json::null()
    },
    "server_time": Json(self.server_time.to_double()),
  }
}
