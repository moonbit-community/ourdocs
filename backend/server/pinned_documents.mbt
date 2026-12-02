///|
fn pinned_document_routes(
  ctx : @moonback.ModuleContext,
  db : @store.Store,
) -> Unit raise {
  ctx.get("/api/account/pinned-documents", (req, res) => {
    guard current_user(db, req) is Some(user) else {
      res.send_json(
        { "error": "session" },
        status=401,
        headers=private_headers(),
      )
      return
    }
    account_reply(res, () => {
      (@json.to_json(db.pinned_documents(user)), 200, private_headers())
    })
  })
  ctx.post("/api/account/pinned-documents", (req, res) => {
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
    let change : @store.PinnedDocumentChange = match metadata_body(req) {
      Some({ "action": String("pin"), "id": String(id), .. }) => Pin(id)
      Some({ "action": String("unpin"), "id": String(id), .. }) => Unpin(id)
      Some(
        {
          "action": String("move"),
          "id": String(id),
          "before": String(before),
          ..
        },
      ) => Move(id, Some(before))
      Some({ "action": String("move"), "id": String(id), "before": Null, .. }) =>
        Move(id, None)
      _ => {
        account_error(res, @store.AccountError::Invalid("pinnedDocuments"))
        return
      }
    }
    account_reply(res, () => {
      (
        @json.to_json(db.update_pinned_documents(user, change)),
        200,
        private_headers(),
      )
    })
  })
}
