///|
fn private_headers() -> Map[String, String] {
  { "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff" }
}

///|
fn current_user(
  db : @store.Store,
  req : @moonback.Request,
) -> @store.User? raise {
  db.current_user(req.cookie().get("ourdocs_session").unwrap_or(""))
}

///|
/// Metadata endpoints accept small JSON objects even with chunked bodies.
async fn metadata_body(
  req : @moonback.Request,
  max_size~ : Int32 = 4096,
) -> Json? {
  let input = req.body.reader()
  let body = @buffer.Buffer()
  while input.read() is Some(chunk) {
    if body.length() + chunk.length() > max_size {
      return None
    }
    body.write_bytesview(chunk[:])
  }
  Some(@json.parse(@utf8.decode(body.to_bytes()))) catch {
    _ => None
  }
}

///|
async fn main {
  let db_path = @env.get_env_var("OURDOCS_DB").unwrap_or(
    "../.preview/ourdocs.sqlite",
  )
  let args = @env.args()
  if args
    is ([_, "migrate-sqlite", source]
    | [_, "migrate-sqlite", source, "--apply"]) {
    guard @env.get_env_var("OURDOCS_PG_DSN") is Some(dsn) else {
      fail("Set OURDOCS_PG_DSN to the PostgreSQL destination.")
    }
    let file = @fs.open(source, mode=ReadOnly)
    file.close()
    let db = @store.Store::open_postgres_for_migration(dsn)
    defer db.close()
    let apply = args.last() == Some("--apply")
    let copied = db.import_sqlite_snapshot(source, apply~)
    let result : Json = {
      "applied": Json(apply),
      "tables": @json.to_json(copied),
    }
    println(result.stringify())
    return
  }
  if args is [_, "migrate-database"] {
    if @env.get_env_var("OURDOCS_EXPECT_DB") is Some(expected) {
      guard db_path == expected else {
        fail("OURDOCS_DB does not match the deployment database path.")
      }
    }
  }
  let db = if args is [_, "migrate-database"] &&
    @env.get_env_var("OURDOCS_PG_DSN") is Some(dsn) {
    @store.Store::open_postgres_for_migration(dsn)
  } else {
    @store.Store::open_configured(db_path)
  }
  defer db.close()
  match args {
    [_, "migrate-database"] => {
      let indexed = db.migrate_database()
      println("Database migration complete. Indexed \{indexed} documents.")
      return
    }
    [_, "import-archive", directory] => {
      import_archive(db, db_path, directory, apply=false)
      return
    }
    [_, "import-archive", directory, "--apply"] => {
      import_archive(db, db_path, directory, apply=true)
      return
    }
    [_, "mcp-stdio"] => {
      serve_mcp_stdio(db)
      return
    }
    [_, ..] if args.length() > 1 =>
      fail(
        "Usage: server.exe [migrate-database | import-archive DIRECTORY [--apply] | migrate-sqlite BACKUP [--apply] | mcp-stdio]",
      )
    _ => ()
  }
  let port = @string.parse_uint(
    @env.get_env_var("OURDOCS_PORT").unwrap_or("4500"),
  )
  guard port > 0 && port <= 65535 else {
    fail("OURDOCS_PORT must be between 1 and 65535")
  }
  let host = @env.get_env_var("OURDOCS_HOST").unwrap_or("127.0.0.1")
  let rooms = Rooms::new()
  let origin = @env.get_env_var("OURDOCS_ORIGIN").unwrap_or(
    "http://127.0.0.1:\{port}",
  )
  let origins = collaboration_origins(
    origin,
    port,
    @env.get_env_var("OURDOCS_PREVIEW") == Some("1"),
  )
  // The configured public origin controls cookie transport behind TLS proxies.
  let secure_cookie = if origin.has_prefix("https://") {
    "; Secure"
  } else {
    ""
  }
  let attachments = AttachmentService::new(db, db_path)
  let trust_account_proxy = match @env.get_env_var("OURDOCS_TRUST_PROXY") {
    Some("1") => true
    Some("0") => false
    None => origin.has_prefix("https://")
    _ => fail("OURDOCS_TRUST_PROXY must be 0 or 1.")
  }
  let mail = account_mail_transport(db_path)
  let app = @moonback.App(ctx => {
    ctx.add_middleware(
      @moonback.Middleware(next => {
        (req, res) => {
          if req.headers.get("X-Ourdocs-User") is Some(expected) &&
            current_user(db, req).map(user => user.id) !=
            Some(expected.to_owned()) {
            res.send_json(
              { "message": "The signed-in account changed." },
              status=401,
              headers=private_headers(),
            )
            return
          }
          next(req, res) catch {
            error => {
              println("Request failed: \{error}")
              res.send_json(
                {
                  "message": "The service is temporarily unavailable. Please try again.",
                },
                status=500,
                headers=private_headers(),
              )
            }
          }
        }
      }),
    )
    ctx.get("/api/health", (_req, res) => {
      if db.ready() {
        res.send_json({ "status": "ok" }, headers=private_headers())
      } else {
        res.send_json(
          { "status": "unavailable" },
          status=503,
          headers=private_headers(),
        )
      }
    })
    ctx.post("/api/login", (req, res) => {
      guard account_source(req) else {
        res.send_json(
          {
            "message": "Invalid request source. Reload the page and try again.",
          },
          status=403,
          headers=private_headers(),
        )
        return
      }
      let body = metadata_body(req).unwrap_or(Json::null())
      if !db.account_limit(
          account_client_key(req, "login-ip", trust_account_proxy),
          30,
          600,
        ) {
        res.send_json(
          { "error": "account.limited" },
          status=429,
          headers=private_headers(),
        )
        return
      }
      guard body
        is { "username": String(identifier), "password": String(password), .. } &&
        identifier.length() <= 254 &&
        password.length() <= 100 else {
        res.send_json(
          { "message": "Enter a username or email address and your password." },
          status=400,
          headers=private_headers(),
        )
        return
      }
      guard db.login(identifier, password) is Some((user, token)) else {
        res.send_json(
          { "message": "Incorrect sign-in details." },
          status=401,
          headers=private_headers(),
        )
        return
      }
      if req.cookie().get("ourdocs_session") is Some(old) {
        db.logout(old)
      }
      let headers = private_headers()
      headers["Set-Cookie"] = "ourdocs_session=\{token}; Path=/; HttpOnly; SameSite=Lax; Max-Age=604800\{secure_cookie}"
      res.send_json(user_response(db, user), headers~)
    })
    ctx.post("/api/logout", (req, res) => {
      guard req.headers.get("X-Ourdocs-Request") == Some("1") else {
        res.send_json(
          {
            "message": "Invalid request source. Reload the page and try again.",
          },
          status=403,
          headers=private_headers(),
        )
        return
      }
      if req.cookie().get("ourdocs_session") is Some(token) {
        db.logout(token)
      }
      let headers = private_headers()
      headers["Set-Cookie"] = "ourdocs_session=; Path=/; HttpOnly; SameSite=Lax; Max-Age=0\{secure_cookie}"
      res.send_void(status=204, headers~)
    })
    ctx.get("/api/me", (req, res) => {
      match current_user(db, req) {
        Some(user) =>
          res.send_json(user_response(db, user), headers=private_headers())
        None =>
          res.send_json(
            { "message": "Sign in to continue." },
            status=401,
            headers=private_headers(),
          )
      }
    })
    ctx.get("/api/spaces/:id/search", (req, res) => {
      guard share_user(db, req, res) is Some(user) else { return }
      let space = req.params["id"].to_owned()
      let query = req.query().get("q").unwrap_or("").trim().to_owned()
      account_reply(res, () => {
        guard db.space(user, space) is Some(_) else {
          raise @store.AccountError::Missing
        }
        guard query.length() <= 160 else {
          raise @store.AccountError::Invalid("query")
        }
        (
          { "results": @json.to_json(db.search_documents(user, space, query)) },
          200,
          private_headers(),
        )
      })
    })
    ctx.get("/api/spaces/:id/documents", (req, res) => {
      guard current_user(db, req) is Some(user) else {
        res.send_json(
          { "message": "Sign in to continue." },
          status=401,
          headers=private_headers(),
        )
        return
      }
      guard db.space(user, req.params["id"].to_owned()) is Some(space) else {
        res.send_json(
          { "message": "Space not found or access denied." },
          status=404,
          headers=private_headers(),
        )
        return
      }
      res.send_json(
        {
          "space": space.to_json(),
          "documents": Json(db.documents(user, space.id)),
          "structure": @json.to_json(db.folder_index(user, space.id)),
        },
        headers=private_headers(),
      )
    })
    ctx.post("/api/spaces/:id/documents", (req, res) => {
      guard req.headers.get("X-Ourdocs-Request") == Some("1") else {
        res.send_json(
          { "message": "Invalid request source." },
          status=403,
          headers=private_headers(),
        )
        return
      }
      guard current_user(db, req) is Some(user) else {
        res.send_json(
          { "message": "Sign in to continue." },
          status=401,
          headers=private_headers(),
        )
        return
      }
      let space_id = req.params["id"].to_owned()
      guard db.space(user, space_id) is Some(_) else {
        res.send_json(
          { "message": "Space not found or access denied." },
          status=404,
          headers=private_headers(),
        )
        return
      }
      let body = metadata_body(req)
      guard body
        is Some(
          { "request_id": String(request_id), "title": String(title), .. },
        ) else {
        res.send_json(
          { "message": "Invalid document request." },
          status=400,
          headers=private_headers(),
        )
        return
      }
      let folder = try {
        match body {
          Some({ "folder_id": value, .. }) => optional_folder_id(Some(value))
          _ => None
        }
      } catch {
        error => {
          account_error(res, error)
          return
        }
      }
      match db.create_document(user, space_id, request_id, title, folder~) {
        Created(document) =>
          res.send_json(
            created_document_json(db, user, document),
            status=201,
            headers=private_headers(),
          )
        Existing(document) =>
          res.send_json(
            created_document_json(db, user, document),
            headers=private_headers(),
          )
        Missing =>
          res.send_json(
            { "message": "Space not found or access denied." },
            status=404,
            headers=private_headers(),
          )
        Invalid =>
          res.send_json(
            { "message": "Invalid document title or request identifier." },
            status=400,
            headers=private_headers(),
          )
      }
    })
    ctx.add_route(Put, "/api/documents/:id/title", (req, res) => {
      guard req.headers.get("X-Ourdocs-Request") == Some("1") else {
        res.send_json(
          { "message": "Invalid request source." },
          status=403,
          headers=private_headers(),
        )
        return
      }
      guard current_user(db, req) is Some(user) else {
        res.send_json(
          { "message": "Sign in to continue." },
          status=401,
          headers=private_headers(),
        )
        return
      }
      let id = req.params["id"].to_owned()
      guard db.document_metadata(user, id) is Some(_) else {
        res.send_json(
          { "message": "Document not found or access denied." },
          status=404,
          headers=private_headers(),
        )
        return
      }
      guard metadata_body(req)
        is Some(
          { "title": String(title), "title_revision": Number(raw, ..), .. },
        ) &&
        raw >= 1 &&
        raw <= 2147483647 &&
        raw == raw.to_int().to_double() else {
        res.send_json(
          { "message": "Invalid document title." },
          status=400,
          headers=private_headers(),
        )
        return
      }
      match db.rename_document(user, id, title, raw.to_int()) {
        Renamed(document) => {
          rooms.refresh_contributors(db, id)
          res.send_json(document.to_json(), headers=private_headers())
        }
        Conflict(document) =>
          res.send_json(
            document.to_json(),
            status=409,
            headers=private_headers(),
          )
        Missing =>
          res.send_json(
            { "message": "Document not found or access denied." },
            status=404,
            headers=private_headers(),
          )
        Invalid =>
          res.send_json(
            { "message": "Use a single-line title of 1 to 200 characters." },
            status=400,
            headers=private_headers(),
          )
      }
    })
    ctx.get(
      "/api/documents/:id/sync",
      @moonback.cancel_on_shutdown().apply((req, res) => {
        rooms.serve(db, req, res, origins)
      }),
    )
    ctx.get("/api/documents/:id/contributors", (req, res) => {
      guard current_user(db, req) is Some(user) else {
        res.send_json(
          { "message": "Sign in to continue." },
          status=401,
          headers=private_headers(),
        )
        return
      }
      guard db.document_contributors(user, req.params["id"].to_owned())
        is Some(contributors) else {
        res.send_json(
          { "message": "Document not found or access denied." },
          status=404,
          headers=private_headers(),
        )
        return
      }
      res.send_json(contributors.to_json(), headers=private_headers())
    })
    ctx.get("/api/documents/:id", (req, res) => {
      guard current_user(db, req) is Some(user) else {
        res.send_json(
          { "message": "Sign in to continue." },
          status=401,
          headers=private_headers(),
        )
        return
      }
      let id = req.params["id"].to_owned()
      guard db.document_access(user, id) is Some(access) &&
        db.document_metadata(user, id) is Some(document) &&
        db.document_state(user, id) is Some(content) &&
        db.document_contributors(user, id) is Some(contributors) else {
        res.send_json(
          { "message": "Document not found or access denied." },
          status=404,
          headers=private_headers(),
        )
        return
      }
      res.send_json(
        {
          "document": document.to_json(),
          "content": content.to_json(),
          "access": access.to_json(),
          "contributors": contributors.to_json(),
          "image_dimensions": @json.to_json(
            db.document_image_dimensions(user, id),
          ),
        },
        headers=private_headers(),
      )
    })
    ctx.add_route(Put, "/api/documents/:id/state", (req, res) => {
      guard req.headers.get("X-Ourdocs-Request") == Some("1") else {
        res.send_json(
          { "message": "Invalid request source." },
          status=403,
          headers=private_headers(),
        )
        return
      }
      guard current_user(db, req) is Some(user) else {
        res.send_json(
          { "message": "Sign in to continue." },
          status=401,
          headers=private_headers(),
        )
        return
      }
      let id = req.params["id"].to_owned()
      guard db.document_metadata(user, id) is Some(_) else {
        res.send_json(
          { "message": "Document not found or access denied." },
          status=404,
          headers=private_headers(),
        )
        return
      }
      // Bound the stream even when Content-Length is missing or untrusted.
      let input = req.body.reader()
      let body = @buffer.Buffer()
      while input.read() is Some(chunk) {
        if body.length() + chunk.length() > 2800000 {
          res.send_json(
            { "message": "Document state is too large." },
            status=413,
            headers=private_headers(),
          )
          return
        }
        body.write_bytesview(chunk[:])
      }
      let request : SaveRequest = @json.from_json(
        @json.parse(@utf8.decode(body.to_bytes())),
      ) catch {
        _ => {
          res.send_json(
            { "message": "Invalid document state." },
            status=400,
            headers=private_headers(),
          )
          return
        }
      }
      match
        db.save_document_state(
          user,
          id,
          request.state,
          request.schema_version,
          request.revision,
        ) {
        Saved(content) => {
          rooms.publish(db, id, content)
          res.send_json(content.to_json(), headers=private_headers())
        }
        Conflict(content) =>
          res.send_json(
            content.to_json(),
            status=409,
            headers=private_headers(),
          )
        Missing =>
          res.send_json(
            { "message": "Document not found or access denied." },
            status=404,
            headers=private_headers(),
          )
        Invalid =>
          res.send_json(
            { "message": "Invalid or incompatible document state." },
            status=400,
            headers=private_headers(),
          )
        TooLarge =>
          res.send_json(
            { "message": "Document state is too large." },
            status=413,
            headers=private_headers(),
          )
      }
    })
    attachments.routes(ctx)
    attachments.transfer_routes(ctx)
    account_routes(
      ctx,
      db,
      origin,
      secure_cookie,
      !(mail is Disabled),
      trust_account_proxy,
    )
    settings_routes(ctx, db, attachments)
    recent_document_routes(ctx, db)
    pinned_document_routes(ctx, db)
    account_identity_routes(ctx, db, mail_enabled=!(mail is Disabled))
    document_management_routes(ctx, db, rooms)
    folder_routes(ctx, db)
    document_sharing_routes(ctx, db, rooms)
    document_comment_routes(ctx, db)
    notification_routes(ctx, db)
    register_mcp_route(ctx, db, origins, rooms)
    register_rest_api(ctx, db, rooms)
    // Never serve the SPA as a successful response to a missing API endpoint.
    ctx.get("/api/*path", (_req, res) => {
      res.send_json(
        { "message": "API endpoint not found." },
        status=404,
        headers=private_headers(),
      )
    })
    let root = @env.get_env_var("OURDOCS_ASSETS").unwrap_or(
      "../.preview/public",
    )
    let assets = @static.new(root~, history_fallback=Some("/index.html"))
    let serve_assets = assets.apply((_req, res) => {
      res.send_text("Not found", status=404)
    })
    let serve_share = (req, res : @moonback.Responder) => {
      serve_assets(
        req,
        @moonback.Responder((status, headers) => {
          let headers = headers.to_mut()
          headers.set("Cache-Control", "no-store")
          headers.set("Referrer-Policy", "no-referrer")
          res.respond(status~, headers~)
        }),
      )
    }
    ctx.get("/shared", serve_share)
    ctx.get("/shared/*path", serve_share)
    ctx.get("/", serve_assets)
    let serve_compressed = compressed_shell_assets(root, serve_assets)
    ctx.get("/*path", (req, res) => {
      if req.path.has_prefix("/shell/") && req.path.contains("/office/") {
        serve_compressed(
          req,
          @moonback.Responder((status, headers) => {
            let headers = headers.to_mut()
            headers.set("Access-Control-Allow-Origin", "*")
            if req.path.has_suffix("/office/index.html") {
              headers.set(
                "Content-Security-Policy", "default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src data: blob:; font-src 'self' data:; base-uri 'none'; form-action 'none'; frame-ancestors 'self'; sandbox allow-scripts",
              )
            }
            res.respond(status~, headers~)
          }),
        )
      } else {
        serve_compressed(req, res)
      }
    })
  })
  defer app.close()
  let server = @moonback.listen(host~, port=port.to_uint16())
  println("Ourdocs: \{origin}")
  @async.with_task_group() <| group => {
    if !(mail is Disabled) {
      group.spawn_bg(no_wait=true, () => account_mail_worker(db, mail, origin))
      group.spawn_bg(no_wait=true, () => {
        while true {
          db.queue_missed_mention_mail() catch {
            _ => ()
          }
          @async.sleep(60000)
        }
      })
    }
    group.spawn_bg(no_wait=true, () => {
      while true {
        attachments.clean() catch {
          _ => ()
        }
        @async.sleep(60000)
      }
    })
    app.serve(server)
  }
}

///|
#derive(@json.FromJson)
priv struct SaveRequest {
  state : String
  schema_version : Int32
  revision : Int32
}
