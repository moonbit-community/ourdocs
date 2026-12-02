///|
fn recent_document_routes(
  ctx : @moonback.ModuleContext,
  db : @store.Store,
) -> Unit raise {
  ctx.get("/api/account/recent-documents", (req, res) => {
    guard current_user(db, req) is Some(user) else {
      res.send_json(
        { "error": "session" },
        status=401,
        headers=private_headers(),
      )
      return
    }
    account_reply(res, () => {
      (@json.to_json(db.recent_documents(user)), 200, private_headers())
    })
  })
  ctx.add_route(Put, "/api/account/recent-documents", (req, res) => {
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
      account_error(res, @store.AccountError::Invalid("recentDocuments"))
      return
    }
    let ids : Array[String] = @json.from_json(body) catch {
      _ => {
        account_error(res, @store.AccountError::Invalid("recentDocuments"))
        return
      }
    }
    account_reply(res, () => {
      (
        @json.to_json(db.import_recent_documents(user, ids)),
        200,
        private_headers(),
      )
    })
  })
  ctx.post("/api/account/recent-documents/:id", (req, res) => {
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
    let id = req.params["id"].to_owned()
    account_reply(res, () => {
      (
        @json.to_json(db.record_recent_document(user, id)),
        200,
        private_headers(),
      )
    })
  })
}
