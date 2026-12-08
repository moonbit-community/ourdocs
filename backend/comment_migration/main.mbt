///|
fn migration_json(path : String) -> Json raise {
  @json.parse(@fs.read_file_to_string(path))
}

///|
fn main raise {
  let args = @env.args()
  let apply = args.last() == Some("--apply")
  if apply {
    args.pop() |> ignore
  }
  let db = match @env.get_env_var("OURDOCS_PG_DSN") {
    Some(dsn) => @store.Store::open_postgres(dsn)
    None => {
      guard @env.get_env_var("OURDOCS_DB") is Some(path) && !path.is_empty() else {
        fail("Set OURDOCS_PG_DSN or OURDOCS_DB to the destination database.")
      }
      @store.Store::open(path)
    }
  }
  defer db.close()
  let result : Json = match args {
    [_, "import", archive, destination] => {
      let archive : @store.CommentImportArchive = @json.from_json(
        migration_json(archive),
      )
      let destination : @store.CommentImportDestination = @json.from_json(
        migration_json(destination),
      )
      @json.to_json(db.import_comments(archive, destination, apply~))
    }
    [_, "link", mapping] | [_, "unlink", mapping] => {
      let mapping : @store.CommentImportAccounts = @json.from_json(
        migration_json(mapping),
      )
      {
        "changed": Json(
          db.link_comment_import_accounts(
            mapping,
            apply~,
            unlink=args[1] == "unlink",
          ),
        ),
      }
    }
    _ =>
      fail(
        "Usage: comment_migration (import archive.json destination.json | link mapping.json | unlink mapping.json) [--apply]",
      )
  }
  let output : Json = { "applied": Json(apply), "result": result }
  println(output.stringify())
}
