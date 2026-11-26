///|
async fn account_write_request(
  db : @store.Store,
  req : @moonback.Request,
  res : @moonback.Responder,
  scope : String,
  limit : Int32,
  seconds : Int32,
) -> (@store.User, Json)? {
  guard account_source(req) else {
    account_error(res, @store.AccountError::Forbidden)
    return None
  }
  let body = metadata_body(req)
  guard current_user(db, req) is Some(user) else {
    res.send_json({ "error": "session" }, status=401, headers=private_headers())
    return None
  }
  guard db.account_limit(scope + ":" + user.id, limit, seconds) else {
    account_error(res, @store.AccountError::Limited)
    return None
  }
  guard body is Some(body) else {
    account_error(res, @store.AccountError::Invalid("fields"))
    return None
  }
  Some((user, body))
}

///|
fn account_identity_routes(
  ctx : @moonback.ModuleContext,
  db : @store.Store,
) -> Unit raise {
  ctx.post("/api/account/username", (req, res) => {
    guard account_write_request(db, req, res, "change-username", 10, 600)
      is Some((user, body)) else {
      return
    }
    guard body
      is { "username": String(username), "current": String(current), .. } else {
      account_error(res, @store.AccountError::Invalid("fields"))
      return
    }
    account_reply(res, () => {
      let updated = db.change_username(user, username, current)
      ({ "username": updated.username }, 200, private_headers())
    })
  })
}
