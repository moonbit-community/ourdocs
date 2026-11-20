///|
#derive(ToJson)
pub(all) struct DocumentContributor {
  id : String
  name : String
}

///|
#derive(ToJson)
pub(all) struct DocumentContributors {
  version : Int32
  people : Array[DocumentContributor]
}

///|
// Attribution follows the accepted write in the same transaction as the edit.
fn Store::record_document_contribution(
  self : Store,
  document : String,
  user : User,
) -> Unit raise {
  let insert =
    #|INSERT INTO document_contributors(document_id, user_id, position)
    #|SELECT d.id, ?, COALESCE((SELECT MAX(position) FROM document_contributors c WHERE c.document_id = d.id), 0) + 1
    #|FROM documents d WHERE d.id = ? AND d.author_id <> ?
    #|ON CONFLICT(document_id, user_id) DO NOTHING
  self.db.execute(insert, [Text(user.id), Text(document), Text(user.id)])
  |> ignore
}

///|
/// The room advertises the version to readers it has already authorized.
pub fn Store::document_contributors_version(
  self : Store,
  document : String,
) -> Int32 raise {
  self.db.query(
    "SELECT COALESCE(MAX(position), 0) FROM document_contributors WHERE document_id = ?",
    [Text(document)],
  )[0].int(0)
}

///|
pub fn Store::document_contributors(
  self : Store,
  user : User,
  document : String,
) -> DocumentContributors? raise {
  guard self.document_access(user, document) is Some(_) else { return None }
  let rows = self.db.query(
    "SELECT u.id, u.display_name, c.position FROM document_contributors c JOIN users u ON u.id = c.user_id WHERE c.document_id = ? ORDER BY c.position",
    [Text(document)],
  )
  Some({
    version: rows.last().map(row => row.int(2)).unwrap_or(0),
    people: rows.map(row => { id: row.text(0), name: row.text(1), }),
  })
}

///|
pub extend DocumentContributor with ToJson::{to_json}

///|
pub extend DocumentContributors with ToJson::{to_json}
