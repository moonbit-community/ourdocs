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
    @store.AccountError::Limited => (429, "account.limited")
    @store.AccountError::Missing => (404, "missing")
    @store.AccountError::Forbidden => (403, "account.forbidden")
    _ => (500, "server")
  }
  res.send_json({ "error": code }, status~, headers=private_headers())
}

///|
fn account_routes(
  ctx : @moonback.ModuleContext,
  db : @store.Store,
  origin : String,
  secure : String,
  mail_enabled : Bool,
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
        "register-ip:" + req.ip().map(ip => ip.to_owned()).unwrap_or("unknown"),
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
    try {
      db.begin_registration(username, display, email, password)
      res.send_json({ "sent": true }, status=202, headers=private_headers())
    } catch {
      error => account_error(res, error)
    }
  })
  ctx.post("/api/register/verify", (req, res) => {
    if !account_source(req) {
      account_error(res, @store.AccountError::Forbidden)
      return
    }
    if !db.account_limit(
        "verify-ip:" + req.ip().map(ip => ip.to_owned()).unwrap_or("unknown"),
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
    try {
      guard db.finish_registration(email, code) is Some(user) else {
        account_error(res, @store.AccountError::Invalid("code"))
        return
      }
      let token = db.create_account_session(user)
      if req.cookie().get("ourdocs_session") is Some(old) {
        db.logout(old)
      }
      res.send_json(user.to_json(), headers=account_headers(token, secure))
    } catch {
      error => account_error(res, error)
    }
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
        "reset-request-ip:" +
        req.ip().map(ip => ip.to_owned()).unwrap_or("unknown"),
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
    try {
      db.request_password_reset(email)
      res.send_json({ "sent": true }, status=202, headers=private_headers())
    } catch {
      error => account_error(res, error)
    }
  })
  ctx.post("/api/password/reset", (req, res) => {
    if !account_source(req) {
      account_error(res, @store.AccountError::Forbidden)
      return
    }
    if !db.account_limit(
        "reset-attempt-ip:" +
        req.ip().map(ip => ip.to_owned()).unwrap_or("unknown"),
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
    try {
      if !db.reset_password(email, code, password) {
        account_error(res, @store.AccountError::Invalid("code"))
        return
      }
      let headers = private_headers()
      headers["Set-Cookie"] = "ourdocs_session=; Path=/; HttpOnly; SameSite=Lax; Max-Age=0\{secure}"
      res.send_json({ "reset": true }, headers~)
    } catch {
      error => account_error(res, error)
    }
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
    res.send_json(
      db.create_space(user, key, name, description).to_json(),
      status=201,
      headers=private_headers(),
    ) catch {
      error => account_error(res, error)
    }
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
    res.send_json(
      {
        "members": Json(db.space_members(user, id)),
        "can_invite": db.owns_space(user, id),
        "invitations": if db.owns_space(user, id) {
          Json(db.space_invitations(user, id))
        } else {
          Json::array([])
        },
      },
      headers=private_headers(),
    ) catch {
      error => account_error(res, error)
    }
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
    try {
      db.invite_to_space(user, req.params["id"].to_owned(), email, origin)
      res.send_json({ "sent": true }, status=202, headers=private_headers())
    } catch {
      error => account_error(res, error)
    }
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
    try {
      db.revoke_invitation(
        user,
        req.params["id"].to_owned(),
        req.params["invitation"].to_owned(),
      )
      res.send_void(status=204, headers=private_headers())
    } catch {
      error => account_error(res, error)
    }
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
