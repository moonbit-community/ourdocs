///|
async fn share_user(
  db : @store.Store,
  req : @moonback.Request,
  res : @moonback.Responder,
  mutation~ : Bool = false,
) -> @store.User? {
  if mutation && !account_source(req) {
    account_error(res, @store.AccountError::Forbidden)
    return None
  }
  guard current_user(db, req) is Some(user) else {
    res.send_json({ "error": "session" }, status=401, headers=private_headers())
    return None
  }
  Some(user)
}

///|
fn document_sharing_routes(
  ctx : @moonback.ModuleContext,
  db : @store.Store,
  rooms : Rooms,
) -> Unit raise {
  ctx.get("/api/shared-documents", (req, res) => {
    guard share_user(db, req, res) is Some(user) else { return }
    account_reply(res, () => {
      (
        { "documents": @json.to_json(db.shared_documents(user)) },
        200,
        private_headers(),
      )
    })
  })
  ctx.post("/api/document-shares/claim", (req, res) => {
    guard share_user(db, req, res, mutation=true) is Some(user) else { return }
    guard metadata_body(req) is Some({ "token": String(token), .. } as body) else {
      account_error(res, @store.AccountError::Missing)
      return
    }
    let join_space = body is { "join_space": True, .. }
    account_reply(res, () => {
      let claim = match db.claim_document_space_share(user, token, join_space) {
        Some(claim) => claim
        None if join_space => raise @store.AccountError::Missing
        None => { "id": Json(db.claim_document_share(user, token)) }
      }
      (claim, 200, private_headers())
    })
  })
  ctx.get("/api/documents/:id/shares", (req, res) => {
    guard share_user(db, req, res) is Some(user) else { return }
    account_reply(res, () => {
      (
        db.document_shares(user, req.params["id"].to_owned()),
        200,
        private_headers(),
      )
    })
  })
  ctx.post("/api/documents/:id/shares", (req, res) => {
    guard share_user(db, req, res, mutation=true) is Some(user) else { return }
    guard metadata_body(req) is Some({ "role": String(role), .. }) else {
      account_error(res, @store.AccountError::Invalid("role"))
      return
    }
    account_reply(res, () => {
      (
        db.create_document_share(user, req.params["id"].to_owned(), role),
        201,
        private_headers(),
      )
    })
  })
  ctx.add_route(Delete, "/api/documents/:id/shares/links/:link", (req, res) => {
    guard share_user(db, req, res, mutation=true) is Some(user) else { return }
    account_reply(res, () => {
      db.disable_document_share(
        user,
        req.params["id"].to_owned(),
        req.params["link"].to_owned(),
      )
      (Json::null(), 204, private_headers())
    })
  })
  ctx.add_route(Delete, "/api/documents/:id/shares/people/:person", (req, res) => {
    guard share_user(db, req, res, mutation=true) is Some(user) else { return }
    account_reply(res, () => {
      let id = req.params["id"].to_owned()
      db.remove_document_share(user, id, req.params["person"].to_owned())
      rooms.refresh_presence(db, id)
      (Json::null(), 204, private_headers())
    })
  })
}
