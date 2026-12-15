///|
fn document_management_routes(
  ctx : @moonback.ModuleContext,
  db : @store.Store,
  rooms : Rooms,
) -> Unit raise {
  ctx.add_route(Delete, "/api/documents/:id", (req, res) => {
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
      db.trash_document(user, req.params["id"].to_owned())
      rooms.refresh_presence(db, req.params["id"].to_owned())
      (Json::null(), 204, private_headers())
    })
  })
  ctx.post("/api/documents/:id/restore", (req, res) => {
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
        db.restore_document(user, req.params["id"].to_owned()).to_json(),
        200,
        private_headers(),
      )
    })
  })
  ctx.get("/api/spaces/:id/trash", (req, res) => {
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
        {
          "documents": Json(
            db.trashed_documents(user, req.params["id"].to_owned()),
          ),
        },
        200,
        private_headers(),
      )
    })
  })
  ctx.add_route(Put, "/api/spaces/:id/documents/order", (req, res) => {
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
    // Ordering can submit every document ID in a directory at once.
    let body = metadata_body(req, max_size=3 * 1024 * 1024)
    guard body is Some({ "documents": Array(values), .. }) else {
      account_error(res, @store.AccountError::Invalid("documentOrder"))
      return
    }
    let order : Array[String] = []
    for value in values {
      guard value is String(id) else {
        account_error(res, @store.AccountError::Invalid("documentOrder"))
        return
      }
      order.push(id)
    }
    account_reply(res, () => {
      let scope = match body {
        Some({ "folder_id": folder, .. }) =>
          @store.FolderOrder(optional_folder_id(Some(folder)))
        _ => @store.SpaceOrder
      }
      db.reorder_documents(user, req.params["id"].to_owned(), order, scope~)
      ({ "saved": true }, 200, private_headers())
    })
  })
}
