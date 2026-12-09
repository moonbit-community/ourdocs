///|
async fn avatar_upload(
  service : AttachmentService,
  req : @moonback.Request,
  user : @store.User,
) -> @store.AccountSettings {
  guard service.uploads.try_acquire() else {
    raise @store.AccountError::Limited
  }
  defer service.uploads.release()
  let source = service.config.temp_root +
    "/" +
    @attachment_storage.new_staging_name()
  let output = service.config.temp_root +
    "/" +
    @attachment_storage.new_staging_name()
  defer {
    @fs.remove(source) catch {
      _ => ()
    }
    @fs.remove(output) catch {
      _ => ()
    }
  }
  @async.with_timeout(20000, () => {
    let file = @fs.create(source, allow_existing=false, permission=0o600)
    {
      defer file.close()
      let reader = req.body.reader()
      let mut total = 0
      while reader.read() is Some(chunk) {
        total += chunk.length()
        if total > 2097152 {
          raise @store.AccountError::Invalid("avatar")
        }
        file.write(chunk)
      }
    }
    let image = @attachment_storage.decode_image(source, output, 1048576)
    if image.width > 512 || image.height > 512 {
      raise @store.AccountError::Invalid("avatar")
    }
    guard current_user(service.db, req).map(user => user.id) == Some(user.id) else {
      raise @store.AccountError::Forbidden
    }
    let file = @fs.open(output, mode=ReadOnly)
    defer file.close()
    service.db.save_avatar(user, file.read_exactly(image.size))
  })
}

///|
fn settings_routes(
  ctx : @moonback.ModuleContext,
  db : @store.Store,
  attachments : AttachmentService,
) -> Unit raise {
  ctx.get("/api/account/mcp-tokens", (req, res) => {
    guard current_user(db, req) is Some(user) else {
      res.send_json(
        { "error": "session" },
        status=401,
        headers=private_headers(),
      )
      return
    }
    account_reply(res, () => {
      (@json.to_json(db.mcp_tokens(user)), 200, private_headers())
    })
  })
  ctx.post("/api/account/mcp-tokens", (req, res) => {
    if !account_source(req) {
      account_error(res, @store.AccountError::Forbidden)
      return
    }
    guard current_user(db, req) is Some(user) else {
      res.send_json(
        { "error": "session" },
        status=401,
        headers=private_headers(),
      )
      return
    }
    guard metadata_body(req) is Some(body) else {
      account_error(res, @store.AccountError::Invalid("mcpToken"))
      return
    }
    guard body is { "label": String(label), .. } else {
      account_error(res, @store.AccountError::Invalid("mcpToken"))
      return
    }
    let write_access = match body {
      { "write": value, .. } =>
        match value {
          True => true
          False => false
          _ => {
            account_error(res, @store.AccountError::Invalid("mcpTokenScopes"))
            return
          }
        }
      _ => false
    }
    let scopes = if write_access { "read write" } else { "read" }
    let space_ids = match body {
      { "space_ids": Array(values), .. } => {
        if !values.all(value => value is String(_)) {
          account_error(res, @store.AccountError::Invalid("mcpTokenSpaces"))
          return
        }
        values.map(value => {
          match value {
            String(id) => id
            _ => ""
          }
        })
      }
      { "space_ids": _, .. } => {
        account_error(res, @store.AccountError::Invalid("mcpTokenSpaces"))
        return
      }
      _ => [user.main_space_id]
    }
    account_reply(res, () => {
      (
        @json.to_json(db.create_mcp_token(user, label, scopes, space_ids)),
        201,
        private_headers(),
      )
    })
  })
  ctx.add_route(Delete, "/api/account/mcp-tokens/:id", (req, res) => {
    if !account_source(req) {
      account_error(res, @store.AccountError::Forbidden)
      return
    }
    guard current_user(db, req) is Some(user) else {
      res.send_json(
        { "error": "session" },
        status=401,
        headers=private_headers(),
      )
      return
    }
    account_reply(res, () => {
      (
        { "revoked": db.revoke_mcp_token(user, req.params["id"].to_owned()) },
        200,
        private_headers(),
      )
    })
  })
  ctx.get("/api/account/settings", (req, res) => {
    guard current_user(db, req) is Some(user) else {
      res.send_json(
        { "error": "session" },
        status=401,
        headers=private_headers(),
      )
      return
    }
    account_reply(res, () => {
      (db.account_settings(user).to_json(), 200, private_headers())
    })
  })
  ctx.add_route(Put, "/api/account/settings", (req, res) => {
    if !account_source(req) {
      account_error(res, @store.AccountError::Forbidden)
      return
    }
    guard current_user(db, req) is Some(user) else {
      res.send_json(
        { "error": "session" },
        status=401,
        headers=private_headers(),
      )
      return
    }
    let body = metadata_body(req)
    guard body
      is Some(
        {
          "display_name": String(name),
          "language": String(language),
          "timezone": String(timezone),
          "appearance": String(appearance),
          "bio": String(bio),
          ..
        },
      ) else {
      account_error(res, @store.AccountError::Invalid("settings"))
      return
    }
    let email_missed_mentions = match body {
      Some({ "email_missed_mentions": True, .. }) => Some(true)
      Some({ "email_missed_mentions": False, .. }) => Some(false)
      Some({ "email_missed_mentions": _, .. }) => {
        account_error(res, @store.AccountError::Invalid("settings"))
        return
      }
      _ => None
    }
    if !supported_timezone(timezone) {
      account_error(res, @store.AccountError::Invalid("settings"))
      return
    }
    account_reply(res, () => {
      (
        db
        .save_account_settings(
          user,
          name,
          language,
          timezone,
          appearance,
          bio,
          email_missed_mentions?,
        )
        .to_json(),
        200,
        private_headers(),
      )
    })
  })
  ctx.add_route(Put, "/api/account/preferences", (req, res) => {
    if !account_source(req) {
      account_error(res, @store.AccountError::Forbidden)
      return
    }
    guard current_user(db, req) is Some(user) else {
      res.send_json(
        { "error": "session" },
        status=401,
        headers=private_headers(),
      )
      return
    }
    guard metadata_body(req)
      is Some({ "field": String(field), "value": String(value), .. }) else {
      account_error(res, @store.AccountError::Invalid("settings"))
      return
    }
    account_reply(res, () => {
      (
        db.patch_preference(user, field, value).to_json(),
        200,
        private_headers(),
      )
    })
  })
  ctx.post("/api/account/avatar", (req, res) => {
    if !account_source(req) {
      account_error(res, @store.AccountError::Forbidden)
      return
    }
    guard current_user(db, req) is Some(user) else {
      res.send_json(
        { "error": "session" },
        status=401,
        headers=private_headers(),
      )
      return
    }
    let settings = avatar_upload(attachments, req, user) catch {
      _ => {
        account_error(res, @store.AccountError::Invalid("avatar"))
        return
      }
    }
    res.send_json(settings.to_json(), headers=private_headers())
  })
  ctx.add_route(Delete, "/api/account/avatar", (req, res) => {
    if !account_source(req) {
      account_error(res, @store.AccountError::Forbidden)
      return
    }
    guard current_user(db, req) is Some(user) else {
      res.send_json(
        { "error": "session" },
        status=401,
        headers=private_headers(),
      )
      return
    }
    account_reply(res, () => {
      (db.remove_avatar(user).to_json(), 200, private_headers())
    })
  })
  ctx.get("/api/users/:user/avatar", (req, res) => {
    guard current_user(db, req) is Some(user) else {
      res.send_void(status=401, headers=private_headers())
      return
    }
    guard db.avatar(user, req.params["user"].to_owned()) is Some(bytes) else {
      res.send_void(status=404, headers=private_headers())
      return
    }
    let headers = private_headers()
    headers["Content-Type"] = "image/png"
    res.respond(headers~).write(bytes)
  })
  ctx.get("/api/account/sessions", (req, res) => {
    guard current_user(db, req) is Some(user) else {
      res.send_json(
        { "error": "session" },
        status=401,
        headers=private_headers(),
      )
      return
    }
    account_reply(res, () => {
      ({ "count": db.session_count(user) }, 200, private_headers())
    })
  })
  ctx.post("/api/account/sessions/revoke", (req, res) => {
    if !account_source(req) {
      account_error(res, @store.AccountError::Forbidden)
      return
    }
    guard current_user(db, req) is Some(user) else {
      res.send_json(
        { "error": "session" },
        status=401,
        headers=private_headers(),
      )
      return
    }
    account_reply(res, () => {
      db.revoke_other_sessions(
        user,
        req.cookie().get("ourdocs_session").unwrap_or(""),
      )
      ({ "count": db.session_count(user) }, 200, private_headers())
    })
  })
  ctx.post("/api/account/password", (req, res) => {
    if !account_source(req) {
      account_error(res, @store.AccountError::Forbidden)
      return
    }
    guard current_user(db, req) is Some(user) else {
      res.send_json(
        { "error": "session" },
        status=401,
        headers=private_headers(),
      )
      return
    }
    if !db.account_limit("change-password:" + user.id, 10, 600) {
      account_error(res, @store.AccountError::Limited)
      return
    }
    guard metadata_body(req)
      is Some({ "current": String(current), "password": String(password), .. }) else {
      account_error(res, @store.AccountError::Invalid("fields"))
      return
    }
    account_reply(res, () => {
      db.change_password(
        user,
        current,
        password,
        req.cookie().get("ourdocs_session").unwrap_or(""),
      )
      ({ "changed": true }, 200, private_headers())
    })
  })
  ctx.get("/api/spaces/:id/settings", (req, res) => {
    guard current_user(db, req) is Some(user) else {
      res.send_json(
        { "error": "session" },
        status=401,
        headers=private_headers(),
      )
      return
    }
    account_reply(res, () => {
      (
        db.space_settings(user, req.params["id"].to_owned()).to_json(),
        200,
        private_headers(),
      )
    })
  })
  ctx.add_route(Put, "/api/spaces/:id/settings", (req, res) => {
    if !account_source(req) {
      account_error(res, @store.AccountError::Forbidden)
      return
    }
    guard current_user(db, req) is Some(user) else {
      res.send_json(
        { "error": "session" },
        status=401,
        headers=private_headers(),
      )
      return
    }
    guard metadata_body(req)
      is Some(
        {
          "name": String(name),
          "description": String(description),
          "icon": String(icon),
          "color": String(color),
          ..
        },
      ) else {
      account_error(res, @store.AccountError::Invalid("space"))
      return
    }
    account_reply(res, () => {
      (
        db
        .update_space_settings(
          user,
          req.params["id"].to_owned(),
          name,
          description,
          icon,
          color,
        )
        .to_json(),
        200,
        private_headers(),
      )
    })
  })
  ctx.add_route(Delete, "/api/spaces/:id/members/:user", (req, res) => {
    if !account_source(req) {
      account_error(res, @store.AccountError::Forbidden)
      return
    }
    guard current_user(db, req) is Some(user) else {
      res.send_json(
        { "error": "session" },
        status=401,
        headers=private_headers(),
      )
      return
    }
    account_reply(res, () => {
      db.remove_space_member(
        user,
        req.params["id"].to_owned(),
        req.params["user"].to_owned(),
      )
      (Json::null(), 204, private_headers())
    })
  })
  ctx.post("/api/spaces/:id/leave", (req, res) => {
    if !account_source(req) {
      account_error(res, @store.AccountError::Forbidden)
      return
    }
    guard current_user(db, req) is Some(user) else {
      res.send_json(
        { "error": "session" },
        status=401,
        headers=private_headers(),
      )
      return
    }
    account_reply(res, () => {
      db.leave_space(user, req.params["id"].to_owned())
      ({ "left": true }, 200, private_headers())
    })
  })
}

///|
fn user_response(db : @store.Store, user : @store.User) -> Json raise {
  let settings = db.account_settings(user)
  {
    "id": user.id,
    "username": user.username,
    "display_name": user.display_name,
    "main_space_id": user.main_space_id,
    "avatar_version": settings.avatar_version,
  }
}

///|
async fn supported_timezone(zone : String) -> Bool {
  if !@store.valid_timezone(zone) {
    return false
  }
  if zone == "system" || zone == "UTC" {
    return true
  }
  try {
    let file = @fs.open("/usr/share/zoneinfo/" + zone, mode=ReadOnly)
    defer file.close()
    file.read_exactly(4) == b"TZif"
  } catch {
    _ => false
  }
}
