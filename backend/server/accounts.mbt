///|
fn account_headers(token : String, secure : String) -> Map[String, String] {
  let headers = private_headers()
  headers["Set-Cookie"] = "ourdocs_session=\{token}; Path=/; HttpOnly; SameSite=Lax; Max-Age=604800\{secure}"
  headers
}

///|
fn account_source(req : @moonback.Request) -> Bool {
  req.headers.get("X-Ourdocs-Request") == Some("1") &&
  req.headers.get("Sec-Fetch-Site") != Some("cross-site")
}

///|
async fn account_error(res : @moonback.Responder, error : Error) -> Unit {
  let (status, code) = match error {
    @store.AccountError::Invalid(field) => (400, "account.invalid." + field)
    @store.AccountError::Conflict => (409, "account.conflict")
    @store.AccountError::ConflictOn(reason) => (409, "account." + reason)
    @store.AccountError::Limited => (429, "account.limited")
    @store.AccountError::Missing => (404, "missing")
    @store.AccountError::Forbidden => (403, "account.forbidden")
    @store.FolderError::DuplicateName => (409, "folders.nameTaken")
    @store.FolderError::NotEmpty => (409, "folders.notEmpty")
    @store.FolderError::Cycle => (409, "folders.invalidMove")
    _ => (500, "server")
  }
  res.send_json({ "error": code }, status~, headers=private_headers())
}

///|
/// Map operation failures before committing headers. A transport failure while
/// writing the response must propagate rather than trigger a second response.
async fn account_reply(
  res : @moonback.Responder,
  action : () -> (Json, Int32, Map[String, String]) raise,
) -> Unit {
  let (body, status, headers) = action() catch {
    error => {
      account_error(res, error)
      return
    }
  }
  if status == 204 {
    res.send_void(status~, headers~)
  } else {
    res.send_json(body, status~, headers~)
  }
}

///|
fn account_routes(
  ctx : @moonback.ModuleContext,
  db : @store.Store,
  origin : String,
  secure : String,
  mail_enabled : Bool,
  trust_account_proxy : Bool,
) -> Unit raise {
  ctx.post("/api/register", (req, res) => {
    if !account_source(req) {
      res.send_json(
        { "error": "account.forbidden" },
        status=403,
        headers=private_headers(),
      )
      return
    }
    if !mail_enabled {
      res.send_json(
        { "error": "account.mailUnavailable" },
        status=503,
        headers=private_headers(),
      )
      return
    }
    if !db.account_limit(
        account_client_key(req, "register-ip", trust_account_proxy),
        20,
        3600,
      ) {
      account_error(res, @store.AccountError::Limited)
      return
    }
    guard metadata_body(req)
      is Some(
        {
          "username": String(username),
          "display_name": String(display),
          "email": String(email),
          "password": String(password),
          ..
        },
      ) else {
      account_error(res, @store.AccountError::Invalid("fields"))
      return
    }
    account_reply(res, () => {
      db.begin_registration(username, display, email, password)
      ({ "sent": true }, 202, private_headers())
    })
  })
  ctx.post("/api/register/verify", (req, res) => {
    if !account_source(req) {
      account_error(res, @store.AccountError::Forbidden)
      return
    }
    if !db.account_limit(
        account_client_key(req, "verify-ip", trust_account_proxy),
        30,
        600,
      ) {
      account_error(res, @store.AccountError::Limited)
      return
    }
    guard metadata_body(req)
      is Some({ "email": String(email), "code": String(code), .. }) else {
      account_error(res, @store.AccountError::Invalid("code"))
      return
    }
    account_reply(res, () => {
      guard db.finish_registration(email, code) is Some(user) else {
        raise @store.AccountError::Invalid("code")
      }
      let token = db.create_account_session(user)
      if req.cookie().get("ourdocs_session") is Some(old) {
        db.logout(old)
      }
      (user_response(db, user), 200, account_headers(token, secure))
    })
  })
  ctx.post("/api/password/forgot", (req, res) => {
    if !account_source(req) {
      account_error(res, @store.AccountError::Forbidden)
      return
    }
    if !mail_enabled {
      res.send_json(
        { "error": "account.mailUnavailable" },
        status=503,
        headers=private_headers(),
      )
      return
    }
    if !db.account_limit(
        account_client_key(req, "reset-request-ip", trust_account_proxy),
        20,
        3600,
      ) {
      account_error(res, @store.AccountError::Limited)
      return
    }
    guard metadata_body(req) is Some({ "email": String(email), .. }) else {
      account_error(res, @store.AccountError::Invalid("email"))
      return
    }
    account_reply(res, () => {
      db.request_password_reset(email)
      ({ "sent": true }, 202, private_headers())
    })
  })
  ctx.post("/api/password/reset", (req, res) => {
    if !account_source(req) {
      account_error(res, @store.AccountError::Forbidden)
      return
    }
    if !db.account_limit(
        account_client_key(req, "reset-attempt-ip", trust_account_proxy),
        30,
        600,
      ) {
      account_error(res, @store.AccountError::Limited)
      return
    }
    guard metadata_body(req)
      is Some(
        {
          "email": String(email),
          "code": String(code),
          "password": String(password),
          ..
        },
      ) else {
      account_error(res, @store.AccountError::Invalid("fields"))
      return
    }
    account_reply(res, () => {
      if !db.reset_password(email, code, password) {
        raise @store.AccountError::Invalid("code")
      }
      let headers = private_headers()
      headers["Set-Cookie"] = "ourdocs_session=; Path=/; HttpOnly; SameSite=Lax; Max-Age=0\{secure}"
      ({ "reset": true }, 200, headers)
    })
  })
  ctx.get("/api/spaces", (req, res) => {
    guard current_user(db, req) is Some(user) else {
      res.send_json(
        { "error": "session" },
        status=401,
        headers=private_headers(),
      )
      return
    }
    res.send_json(
      { "spaces": Json(db.spaces(user)) },
      headers=private_headers(),
    )
  })
  ctx.add_route(Put, "/api/spaces/order", (req, res) => {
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
    guard metadata_body(req) is Some({ "spaces": Array(values), .. }) else {
      account_error(res, @store.AccountError::Invalid("spaceOrder"))
      return
    }
    let order : Array[String] = []
    for value in values {
      guard value is String(id) else {
        account_error(res, @store.AccountError::Invalid("spaceOrder"))
        return
      }
      order.push(id)
    }
    account_reply(res, () => {
      db.reorder_spaces(user, order)
      ({ "saved": true }, 200, private_headers())
    })
  })
  ctx.post("/api/spaces", (req, res) => {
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
          "request_id": String(key),
          "name": String(name),
          "description": String(description),
          ..
        },
      ) else {
      account_error(res, @store.AccountError::Invalid("space"))
      return
    }
    account_reply(res, () => {
      (
        db.create_space(user, key, name, description).to_json(),
        201,
        private_headers(),
      )
    })
  })
  ctx.get("/api/spaces/:id/members", (req, res) => {
    guard current_user(db, req) is Some(user) else {
      res.send_json(
        { "error": "session" },
        status=401,
        headers=private_headers(),
      )
      return
    }
    let id = req.params["id"].to_owned()
    account_reply(res, () => {
      let body : Json = {
        "members": Json(db.space_members(user, id)),
        "can_invite": db.owns_space(user, id),
        "invitations": if db.owns_space(user, id) {
          Json(db.space_invitations(user, id))
        } else {
          Json::array([])
        },
      }
      (body, 200, private_headers())
    })
  })
  ctx.post("/api/spaces/:id/invitations", (req, res) => {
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
    if !mail_enabled {
      res.send_json(
        { "error": "account.mailUnavailable" },
        status=503,
        headers=private_headers(),
      )
      return
    }
    guard metadata_body(req) is Some({ "email": String(email), .. }) else {
      account_error(res, @store.AccountError::Invalid("email"))
      return
    }
    account_reply(res, () => {
      db.invite_to_space(user, req.params["id"].to_owned(), email, origin)
      ({ "sent": true }, 202, private_headers())
    })
  })
  ctx.post("/api/spaces/:id/invitations/:invitation/revoke", (req, res) => {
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
      db.revoke_invitation(
        user,
        req.params["id"].to_owned(),
        req.params["invitation"].to_owned(),
      )
      (Json::null(), 204, private_headers())
    })
  })
  ctx.get("/api/invitations/:code", (req, res) => {
    guard current_user(db, req) is Some(user) else {
      res.send_json(
        { "error": "session" },
        status=401,
        headers=private_headers(),
      )
      return
    }
    guard db.invitation_space(user, req.params["code"].to_owned())
      is Some(space) else {
      res.send_json(
        { "error": "account.invitationUnavailable" },
        status=404,
        headers=private_headers(),
      )
      return
    }
    res.send_json(space.to_json(), headers=private_headers())
  })
  ctx.post("/api/invitations/:code/accept", (req, res) => {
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
    guard db.accept_space_invitation(user, req.params["code"].to_owned())
      is Some(space) else {
      res.send_json(
        { "error": "account.invitationUnavailable" },
        status=404,
        headers=private_headers(),
      )
      return
    }
    res.send_json(space.to_json(), headers=private_headers())
  })
}
