///|
fn optional_folder_id(value : Json?) -> String? raise {
  match value {
    Some(String(id)) => Some(id)
    Some(Null) | None => None
    _ => raise @store.AccountError::Invalid("folder")
  }
}

///|
fn created_document_json(
  db : @store.Store,
  user : @store.User,
  document : @store.Document,
) -> Json raise {
  let json = document.to_json()
  if json is Object(fields) {
    fields["folder_id"] = db
      .document_folder(user, document.id)
      .map(id => Json(id))
      .unwrap_or(Json::null())
  }
  json
}

///|
fn folder_routes(
  ctx : @moonback.ModuleContext,
  db : @store.Store,
) -> Unit raise {
  ctx.post("/api/spaces/:id/folders", (req, res) => {
    guard share_user(db, req, res, mutation=true) is Some(user) else { return }
    let body = metadata_body(req)
    account_reply(res, () => {
      guard body
        is Some({ "name": String(name), "request_id": String(key), .. }) else {
        raise @store.AccountError::Invalid("folder")
      }
      let parent = match body {
        Some({ "parent_id": value, .. }) => optional_folder_id(Some(value))
        _ => None
      }
      let folder = db.create_folder(
        user,
        req.params["id"].to_owned(),
        parent,
        name,
        key,
      )
      (@json.to_json(folder), 201, private_headers())
    })
  })
  ctx.add_route(Put, "/api/spaces/:id/folders/:folder", (req, res) => {
    guard share_user(db, req, res, mutation=true) is Some(user) else { return }
    let body = metadata_body(req)
    account_reply(res, () => {
      let change = match body {
        Some({ "name": String(name), .. }) => @store.RenameFolder(name)
        Some({ "parent_id": value, .. }) =>
          @store.MoveFolder(optional_folder_id(Some(value)))
        _ => raise @store.AccountError::Invalid("folder")
      }
      let folder = db.update_folder(
        user,
        req.params["id"].to_owned(),
        req.params["folder"].to_owned(),
        change,
      )
      (@json.to_json(folder), 200, private_headers())
    })
  })
  ctx.add_route(Put, "/api/spaces/:id/folders/:folder/placement", (req, res) => {
    guard share_user(db, req, res, mutation=true) is Some(user) else { return }
    let body = metadata_body(req)
    account_reply(res, () => {
      guard body is Some({ "parent_id": parent, "before_id": before, .. }) else {
        raise @store.AccountError::Invalid("folderOrder")
      }
      let space = req.params["id"].to_owned()
      ignore(
        db.update_folder(
          user,
          space,
          req.params["folder"].to_owned(),
          @store.PlaceFolder(
            optional_folder_id(Some(parent)),
            optional_folder_id(Some(before)),
          ),
        ),
      )
      (
        @json.to_json(db.folder_index(user, space).folders),
        200,
        private_headers(),
      )
    })
  })
  ctx.add_route(Delete, "/api/spaces/:id/folders/:folder", (req, res) => {
    guard share_user(db, req, res, mutation=true) is Some(user) else { return }
    account_reply(res, () => {
      db.delete_folder(
        user,
        req.params["id"].to_owned(),
        req.params["folder"].to_owned(),
      )
      (Json::null(), 204, private_headers())
    })
  })
  ctx.add_route(Put, "/api/documents/:id/folder", (req, res) => {
    guard share_user(db, req, res, mutation=true) is Some(user) else { return }
    let body = metadata_body(req)
    account_reply(res, () => {
      guard body is Some({ "folder_id": value, .. }) else {
        raise @store.AccountError::Invalid("folder")
      }
      let before = match body {
        Some({ "before_id": String(id), .. }) => Some(id)
        Some({ "before_id": Null, .. }) => None
        Some({ "before_id": _, .. }) =>
          raise @store.AccountError::Invalid("documentOrder")
        _ => None
      }
      db.move_document_to_folder(
        user,
        req.params["id"].to_owned(),
        optional_folder_id(Some(value)),
        before~,
      )
      (Json::null(), 204, private_headers())
    })
  })
}
