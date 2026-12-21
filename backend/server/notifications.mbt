///|
fn notification_routes(
  ctx : @moonback.ModuleContext,
  db : @store.Store,
) -> Unit raise {
  ctx.get("/api/documents/:id/mention-candidates", (req, res) => {
    guard share_user(db, req, res) is Some(user) else { return }
    let query = req.query().get("q").unwrap_or("")
    account_reply(res, () => {
      (
        @json.to_json(
          db.mention_candidates(
            user,
            req.params["id"].to_owned(),
            query,
            include_invited=req.query().get("scope").unwrap_or("") != "comment",
          ),
        ),
        200,
        private_headers(),
      )
    })
  })
  ctx.get("/api/documents/:id/mention-people/:person", (req, res) => {
    guard share_user(db, req, res) is Some(user) else { return }
    account_reply(res, () => {
      guard db.mention_profile(
          user,
          req.params["id"].to_owned(),
          req.params["person"].to_owned(),
        )
        is Some(profile) else {
        raise @store.AccountError::Missing
      }
      (@json.to_json(profile), 200, private_headers())
    })
  })
  ctx.get("/api/documents/:id/mention-people/:person/avatar", (req, res) => {
    guard share_user(db, req, res) is Some(user) else { return }
    let headers = private_headers()
    guard db.mention_avatar(
        user,
        req.params["id"].to_owned(),
        req.params["person"].to_owned(),
      )
      is Some(bytes) else {
      res.send_void(status=404, headers~)
      return
    }
    headers["Content-Type"] = "image/png"
    res.respond(headers~).write(bytes)
  })
  ctx.get("/api/notifications", (req, res) => {
    guard share_user(db, req, res) is Some(user) else { return }
    let query = req.query()
    account_reply(res, () => {
      let before = @string.parse_int64(query.get("before").unwrap_or("0")) catch {
        _ => raise @store.AccountError::Invalid("cursor")
      }
      (
        @json.to_json(
          db.notifications(
            user,
            before,
            query.get("unread") == Some("1"),
            summary=query.get("summary") == Some("1"),
            include_comments=query.get("comments") == Some("1"),
          ),
        ),
        200,
        private_headers(),
      )
    })
  })
  ctx.post("/api/notifications/read", (req, res) => {
    guard share_user(db, req, res, mutation=true) is Some(user) else { return }
    let include_comments = req.query().get("comments") == Some("1")
    let body = metadata_body(req)
    account_reply(res, () => {
      let id = match body {
        Some({ "id": String(id), .. }) => {
          let value = @string.parse_int64(id) catch {
            _ => raise @store.AccountError::Invalid("id")
          }
          if value == 0L || (value < 0L && !include_comments) {
            raise @store.AccountError::Invalid("id")
          }
          Some(value)
        }
        Some({ "all": True, .. }) => None
        _ => raise @store.AccountError::Invalid("id")
      }
      db.read_notifications(user, id, include_comments~)
      (Json::null(), 204, private_headers())
    })
  })
}
