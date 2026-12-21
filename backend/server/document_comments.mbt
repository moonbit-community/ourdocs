///|
fn comment_cursor(value : String?) -> Int64 raise {
  let cursor = @string.parse_int64(value.unwrap_or("0")) catch {
    _ => raise @store.AccountError::Invalid("cursor")
  }
  guard cursor >= 0L else { raise @store.AccountError::Invalid("cursor") }
  cursor
}

///|
fn comment_post(
  db : @store.Store,
  user : @store.User,
  document : String,
  body : Json?,
  thread~ : String? = None,
) -> Json raise {
  guard body
    is Some({ "text": String(text), "request_id": String(request_id), .. }) else {
    raise @store.AccountError::Invalid("comment")
  }
  let target : @store.CommentTarget? = match body {
    Some(
      { "target": { "anchor": String(anchor), "focus": String(focus), .. }, .. },
    ) if thread is None => Some({ anchor, focus, })
    Some({ "target": Null, .. }) => None
    Some({ "target": _, .. }) =>
      raise @store.AccountError::Invalid("commentAnchor")
    _ => None
  }
  match body {
    Some({ "resolve": True, .. }) if thread is Some(thread) => {
      let (id, resolved) = db.reply_and_resolve_document_comment(
        user, document, thread, request_id, text,
      )
      return { "id": Json(id), "resolved": Json(resolved) }
    }
    Some({ "resolve": False, .. }) => ()
    Some({ "resolve": _, .. }) => raise @store.AccountError::Invalid("comment")
    _ => ()
  }
  {
    "id": Json(
      db.post_document_comment(
        user,
        document,
        request_id,
        text,
        thread~,
        target~,
      ),
    ),
  }
}

///|
fn document_comment_routes(
  ctx : @moonback.ModuleContext,
  db : @store.Store,
) -> Unit raise {
  ctx.get("/api/documents/:id/comments", (req, res) => {
    guard share_user(db, req, res) is Some(user) else { return }
    let query = req.query()
    account_reply(res, () => {
      let document = req.params["id"].to_owned()
      if query.get("anchors") == Some("1") {
        let payload = if query.get("summary") == Some("1") {
          @json.to_json(db.document_comment_summary(user, document))
        } else {
          @json.to_json(db.document_comment_anchors(user, document))
        }
        return (payload, 200, private_headers())
      }
      (
        @json.to_json(
          db.document_comments(
            user,
            document,
            query.get("resolved") == Some("1"),
            comment_cursor(query.get("before")),
          ),
        ),
        200,
        private_headers(),
      )
    })
  })
  ctx.get("/api/documents/:id/comments/:thread", (req, res) => {
    guard share_user(db, req, res) is Some(user) else { return }
    let query = req.query()
    account_reply(res, () => {
      (
        @json.to_json(
          db.document_comment(
            user,
            req.params["id"].to_owned(),
            req.params["thread"].to_owned(),
            comment_cursor(query.get("before")),
            reply_request=query.get("reply_request"),
          ),
        ),
        200,
        private_headers(),
      )
    })
  })
  ctx.post("/api/documents/:id/comments", (req, res) => {
    guard share_user(db, req, res, mutation=true) is Some(user) else { return }
    let body = metadata_body(req, max_size=32768)
    account_reply(res, () => {
      (
        comment_post(db, user, req.params["id"].to_owned(), body),
        201,
        private_headers(),
      )
    })
  })
  ctx.post("/api/documents/:id/comments/:thread/replies", (req, res) => {
    guard share_user(db, req, res, mutation=true) is Some(user) else { return }
    let body = metadata_body(req, max_size=32768)
    account_reply(res, () => {
      (
        comment_post(
          db,
          user,
          req.params["id"].to_owned(),
          body,
          thread=Some(req.params["thread"].to_owned()),
        ),
        201,
        private_headers(),
      )
    })
  })
  ctx.add_route(Put, "/api/documents/:id/comments/:thread", (req, res) => {
    guard share_user(db, req, res, mutation=true) is Some(user) else { return }
    let body = metadata_body(req)
    account_reply(res, () => {
      let resolved = match body {
        Some({ "resolved": True, .. }) => true
        Some({ "resolved": False, .. }) => false
        _ => raise @store.AccountError::Invalid("comment")
      }
      db.resolve_document_comment(
        user,
        req.params["id"].to_owned(),
        req.params["thread"].to_owned(),
        resolved,
      )
      (Json::null(), 204, private_headers())
    })
  })
}
